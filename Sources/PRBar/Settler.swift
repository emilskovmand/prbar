import Foundation
import PRBarCore

/// Agents you settle in the Agents window. T3 Code does it, and PRBar looks whether it did, so both agree.
final class Settler: ObservableObject {
    enum State: Equatable {
        case settling
        case settled
        case undoing
        /// T3 Code didn't, and why.
        case refused(String)
    }

    struct Entry {
        /// As it was, since a settled agent isn't among the others any more.
        let linked: Store.LinkedAgent
        let summary: T3Work.Summary
        var state = State.settling
        /// Settled from its large view, which closes; the board says so then.
        var fromView = false
        var undoWanted = false

        /// Settling ends the agent's session in T3 Code, and with it the job it waits for.
        var stoppedJob: Bool { linked.agent.waits.contains { $0.kind == .job } }
    }

    /// How long you can undo.
    static let undoTime: TimeInterval = 8

    @Published private(set) var entries: [String: Entry] = [:]
    /// Has T3 Code settle a thread or take that back, and answers with what went wrong, if anything.
    var ask: (_ thread: String, _ settles: Bool, _ done: @escaping (String?) -> Void) -> Void = { _, _, done in done("PRBar isn't connected to T3 Code") }
    private let undoTime: TimeInterval
    /// Those that may go. They wait while your mouse is over the cards, so the next card doesn't slide under it.
    private var done: Set<String> = []
    var isHeld = false { didSet { if !isHeld { clear() } } }

    /// The ones that keep their card. Those you settled from the large view are only mentioned.
    var kept: Set<String> { Set(entries.filter { !$0.value.fromView }.keys) }

    init(undoTime: TimeInterval = Settler.undoTime) { self.undoTime = undoTime }

    static func canSettle(_ agent: Agent) -> Bool { agent.kind == .t3 && agent.id.hasPrefix("t3:") }

    func settle(_ linked: Store.LinkedAgent, _ summary: T3Work.Summary, fromView: Bool = false) {
        let id = linked.id
        if case .refused? = entries[id]?.state { entries[id] = nil }
        guard Self.canSettle(linked.agent), entries[id] == nil else { return }
        entries[id] = Entry(linked: linked, summary: summary, fromView: fromView)
        ask(String(id.dropFirst(3)), true) { [weak self] problem in
            guard let self, let entry = self.entries[id] else { return }
            if let problem { return self.refuse(id, problem) }
            if entry.undoWanted { return self.takeBack(id) }
            self.entries[id]?.state = .settled
            self.leave(id, after: self.undoTime, if: .settled)
        }
    }

    func undo(_ id: String) {
        switch entries[id]?.state {
        case .settling:
            // T3 Code is at it; taken back as soon as it's done.
            entries[id]?.undoWanted = true
            entries[id]?.state = .undoing
        case .settled:
            done.remove(id)
            takeBack(id)
        case .undoing, .refused, nil: break
        }
    }

    private func takeBack(_ id: String) {
        entries[id]?.state = .undoing
        ask(String(id.dropFirst(3)), false) { [weak self] problem in
            guard let self else { return }
            if let problem { return self.refuse(id, problem) }
            // Until it's among the open agents again.
            self.leave(id, after: 2.5, if: .undoing)
        }
    }

    private func refuse(_ id: String, _ problem: String) {
        entries[id]?.state = .refused(problem)
        leave(id, after: 12, if: .refused(problem))
    }

    private func leave(_ id: String, after time: TimeInterval, if state: State) {
        DispatchQueue.main.asyncAfter(deadline: .now() + time) { [weak self] in
            guard let self, self.entries[id]?.state == state else { return }
            self.done.insert(id)
            if !self.isHeld || self.entries[id]?.fromView == true || state != .settled { self.clear(only: id) }
        }
    }

    private func clear(only one: String? = nil) {
        for id in one.map({ [$0] }) ?? Array(done) { entries[id] = nil }
        if let one { done.remove(one) } else { done = [] }
    }

    /// What T3 Code says when it won't, in a short line.
    static func reason(_ answer: String) -> String {
        if answer.contains("still running") { return "It's still running. Stop it first." }
        if answer.contains("approval or question") { return "It waits for your answer. Give that first." }
        if answer.contains("queued message") { return "It has a message waiting to be sent. Send or remove that first." }
        struct Failure: Decodable { let message: String }
        let start = answer.firstIndex(of: "{").map { String(answer[$0...]) } ?? ""
        let message = (try? JSONDecoder().decode(Failure.self, from: Data(start.utf8)))?.message ?? answer
        return "T3 Code didn't do it: \(message.prefix(160))"
    }
}
