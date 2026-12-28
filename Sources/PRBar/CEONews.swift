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

    /// Reads the CEO's answer, where a line "[thread <id>]" starts the part about that thread.
    init(answer: String, about watched: [Watched]) {
        var parts: [Part] = []
        var lines: [String] = []
        var current: Watched?
        var opening = ""
        func close() {
            let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            lines = []
            guard !text.isEmpty else { return }
            if let current {
                parts.append(Part(text: opening + text, about: [current]))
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
            } else {
                lines.append(line)
            }
        }
        close()
        if !opening.isEmpty {
            // Not marked: it's about the agents it names, or else about all of them.
            let named = watched.filter { opening.contains($0.title) }
            let rest = named.isEmpty ? watched : named
            parts.append(Part(text: opening.trimmingCharacters(in: .whitespacesAndNewlines), about: rest))
        }
        self.parts = parts
    }

    init(parts: [Part]) { self.parts = parts }
}
