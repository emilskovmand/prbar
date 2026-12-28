import Foundation
import PRBarCore

/// The chat you have open while you write to the CEO, so "this one" means something to it.
struct OpenChat: Codable, Equatable {
    enum Place: String, Codable { case prbar, t3 }

    let place: Place
    /// The agent's id; "t3:" and the thread's for one in T3 Code.
    let agent: String
    let title: String
    var project: String? = nil
    /// Where it runs: "T3 Code", "CLI"…
    var source = "T3 Code"
    /// The screenshot you have in front of you, and when it was taken.
    var shot: String? = nil
    var shotAt: Date? = nil
    /// When you looked at it last, for one in T3 Code.
    var viewedAt: Date? = nil

    var threadID: String? { agent.hasPrefix("t3:") ? String(agent.dropFirst(3)) : nil }

    /// What the CEO gets with your message.
    var prompt: String {
        var facts = [threadID.map { "T3 Code thread \($0)" } ?? "it runs outside T3 Code (\(source)), so you can't reach it"]
        if let project { facts.append("project \(project)") }
        var text = switch place {
        case .prbar: "the user had \"\(title)\" open in PRBar when they sent this"
        case .t3: "\"\(title)\" was the thread the user looked at last in T3 Code when they sent this"
        }
        text += " (\(facts.joined(separator: ", ")))"
        if let shot { text += ", showing its screenshot \(shot)\(shotAt.map { " from \(relativeTime($0)) earlier" } ?? "")" }
        return "[From PRBar, not the user: \(text).]"
    }
}
