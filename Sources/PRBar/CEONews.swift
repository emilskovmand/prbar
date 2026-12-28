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

    /// Reads the CEO's answer, where a line "[thread <id>]" starts the part about that thread, and lines with
    /// "[question]" and "[option]" are what you can answer with a click. `asked` has the questions agents
    /// asked with their question tool, by agent id; those are shown as they are.
    init(answer: String, about watched: [Watched], asked: [String: QuestionSet] = [:], permissions: Set<String> = []) {
        var parts: [Part] = []
        var lines: [String] = []
        var found: [QuestionSet.Question] = []
        var current: Watched?
        var opening = ""
        func close() {
            let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let questions = found
            lines = []
            found = []
            guard !text.isEmpty || !questions.isEmpty else { return }
            if let current {
                let wrote = questions.isEmpty ? nil : QuestionSet(id: "asked-\(UUID().uuidString)", threadID: current.threadID, title: current.title,
                                                                  questions: questions, isRequest: false)
                parts.append(Part(text: (opening + text).trimmingCharacters(in: .whitespacesAndNewlines), about: [current],
                                  questions: asked[current.agent] ?? wrote, needsPermission: permissions.contains(current.agent) ? true : nil))
                opening = ""
            } else {
                opening += text + "\n\n"
            }
        }
        for line in answer.components(separatedBy: "\n") {
            let marker = line.trimmingCharacters(in: CharacterSet(charactersIn: " *`"))
            if marker.hasPrefix("[thread "), marker.hasSuffix("]") {
                close()
                let id = marker.dropFirst("[thread ".count).dropLast()
                current = watched.first { $0.threadID == id }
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
        if !opening.isEmpty {
            // Not marked: it's about the agents it names, or else about all of them.
            let named = watched.filter { opening.contains($0.title) }
            let rest = named.isEmpty ? watched : named
            let only = rest.count == 1 ? rest[0].agent : nil
            parts.append(Part(text: opening.trimmingCharacters(in: .whitespacesAndNewlines), about: rest, questions: only.flatMap { asked[$0] },
                              needsPermission: only.map(permissions.contains) == true ? true : nil))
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
