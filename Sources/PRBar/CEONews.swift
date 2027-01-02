import Foundation
import PRBarCore

/// Something the CEO wrote on its own, in parts: each is about an agent, and stops needing you when what
/// it asks for has been dealt with, wherever you did that.
struct CEONews: Codable, Equatable {
    /// An agent a part is about, as it was when the CEO heard that it stopped.
    struct Watched: Codable, Equatable {
        /// The agent's id, "t3:" and the thread's.
        let agent: String
        let title: String
        let since: Date
        /// The questions and permission requests it had open. Without any, it had finished its turn.
        var requests: [String] = []
        /// Its pull request, as "owner/repo#number".
        var pr: String? = nil
        /// How it was dealt with, once it was.
        var outcome: Outcome? = nil

        var threadID: String { String(agent.dropFirst(3)) }
    }

    enum Outcome: String, Codable {
        case approved, denied, answered, merged
        /// Dealt with, without knowing how.
        case handled

        var label: String { rawValue.capitalized }
    }

    struct Part: Codable, Equatable {
        let text: String
        var about: [Watched]
        /// What you can answer right here.
        var questions: QuestionSet? = nil
        /// How you answered, by question id.
        var given: [String: QuestionAnswer]? = nil
        /// It wants a permission, which only you can give, in T3 Code.
        var needsPermission: Bool? = nil

        /// Nil while any of its agents still needs you.
        var outcome: Outcome? {
            let outcomes = about.compactMap(\.outcome)
            guard !outcomes.isEmpty, outcomes.count == about.count else { return nil }
            return Set(outcomes).count == 1 ? outcomes[0] : .handled
        }
    }

    var parts: [Part]

    var isHandled: Bool { !parts.isEmpty && parts.allSatisfy { $0.outcome != nil } }
    var text: String { parts.map(\.text).joined(separator: "\n\n") }

    /// A message for each thread, so you can deal with one and leave the others. Parts about the same threads stay together.
    var messages: [CEONews] {
        var messages: [CEONews] = []
        for part in parts {
            let agents = Set(part.about.map(\.agent))
            if !agents.isEmpty, let i = messages.firstIndex(where: { Set($0.parts[0].about.map(\.agent)) == agents }) {
                messages[i].parts.append(part)
            } else {
                messages.append(CEONews(parts: [part]))
            }
        }
        return messages
    }

    /// Reads the CEO's answer, where a line "[thread <id>]" starts the part about that thread ("[thread <id> + <id>]"
    /// when two can't do without each other), and lines with "[question]" and "[option]" are what you can answer with
    /// a click. `others` are open threads that the CEO wasn't asked about, but may write about. `asked` has the
    /// questions agents asked with their question tool, by agent id; those are shown as they are.
    init(answer: String, about watched: [Watched], others: [Watched] = [], asked: [String: QuestionSet] = [:], permissions: Set<String> = []) {
        let known = watched + others
        var parts: [Part] = []
        var lines: [String] = []
        var found: [QuestionSet.Question] = []
        /// The threads of the part being read, or nil before the first one.
        var current: [Watched]?
        var opening = ""

        func linked(in text: String) -> [Watched] { known.filter { Threads.links(text, to: $0.threadID) } }

        func add(_ text: String, _ about: [Watched], _ questions: [QuestionSet.Question] = []) {
            let waiting = about.filter { asked[$0.agent] != nil || permissions.contains($0.agent) }
            if about.count > 1, waiting.count > 1 {
                // Each has something of its own to answer.
                for one in about { add(text, [one]) }
                return
            }
            let about = waiting + about.filter { one in !waiting.contains { $0.agent == one.agent } }
            let wrote = about.first.flatMap { first in
                questions.isEmpty ? nil : QuestionSet(id: "asked-\(UUID().uuidString)", threadID: first.threadID, title: first.title, questions: questions, isRequest: false)
            }
            parts.append(Part(text: text, about: about, questions: about.first.flatMap { asked[$0.agent] } ?? wrote,
                              needsPermission: about.first.map { permissions.contains($0.agent) } == true ? true : nil))
        }

        func close() {
            let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let questions = found
            lines = []
            found = []
            guard !text.isEmpty || !questions.isEmpty else { return }
            guard var about = current else { return opening = text }
            // A thread PRBar doesn't know. It's never about the others, whose pictures and questions aren't its own.
            if about.isEmpty { about = linked(in: text) }
            let first = linked(in: opening)
            if !first.allSatisfy({ one in about.contains { $0.agent == one.agent } }) {
                add(opening, first)
                opening = ""
            }
            add([opening, text].filter { !$0.isEmpty }.joined(separator: "\n\n"), about, questions)
            opening = ""
        }

        for line in answer.components(separatedBy: "\n") {
            let marker = line.trimmingCharacters(in: CharacterSet(charactersIn: " *`"))
            if marker.hasPrefix("[thread "), marker.hasSuffix("]") {
                close()
                let ids = marker.dropFirst("[thread ".count).dropLast().components(separatedBy: "+").map { $0.trimmingCharacters(in: .whitespaces) }
                current = known.filter { ids.contains($0.threadID) }
            } else if let question = Self.value(of: "question", in: line) {
                found.append(.init(id: "\(found.count)", text: question))
            } else if let option = Self.value(of: "option", in: line), !found.isEmpty {
                let split = option.components(separatedBy: " | ")
                found[found.count - 1].options.append(.init(label: split[0], description: split.count > 1 ? split.dropFirst().joined(separator: " | ") : nil))
            } else {
                lines.append(line)
            }
        }
        close()
        if !opening.isEmpty, parts.isEmpty {
            // Not marked: it's about the agents it names, or else about all of them.
            let named = known.filter { one in Threads.links(opening, to: one.threadID) || watched.contains(one) && opening.contains(one.title) }
            add(opening, named.isEmpty ? watched : named)
        }
        self.parts = parts
    }

    init(parts: [Part]) { self.parts = parts }

    private static func value(of mark: String, in line: String) -> String? {
        let line = line.trimmingCharacters(in: CharacterSet(charactersIn: " *`-"))
        guard line.lowercased().hasPrefix("[\(mark)]") else { return nil }
        let value = line.dropFirst(mark.count + 2).trimmingCharacters(in: CharacterSet(charactersIn: " *"))
        return value.isEmpty ? nil : value
    }
}
