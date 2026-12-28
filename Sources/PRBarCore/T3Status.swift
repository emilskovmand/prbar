import Foundation

/// Whether a T3 Code thread is working, by the rule behind T3's own "Working" shelf, so PRBar's numbers
/// match T3's. A thread whose turn is over still counts while work it waits for goes on in the background.
struct T3Status: Equatable {
    /// Something still going on after a turn, by T3's kinds: a command or monitor just runs along, unless the
    /// agent waits for it; a subagent or another background task always holds the thread.
    struct BackgroundTask: Decodable, Equatable {
        var taskId: String?
        var kind: String?
        var awaited: Bool?

        var holdsThread: Bool { awaited == true || kind == "subagent" || kind == "background_task" }
    }

    /// The thread or one of its subagents asks you something, or for permission.
    var hasRequest = false
    /// The status of the run in progress, or else of the last one.
    var run: String?
    /// Its run only waits for other threads (`t3_thread_wait`).
    var waitsForThreads = false
    var background: [BackgroundTask] = []
    /// It planned, and the plan waits for your go-ahead.
    var hasOpenPlan = false

    private static let inTurn: Set = ["preparing", "starting", "running"]

    /// T3 only looks at background work once a turn is over.
    static func canHaveBackground(run: String?) -> Bool { run.map { !inTurn.contains($0) && $0 != "queued" && $0 != "rolled_back" } ?? true }

    var state: AgentState {
        if hasRequest { return .needsYou }
        if let run, Self.inTurn.contains(run) || run == "queued" { return waitsForThreads && run == "running" ? .watching : .working }
        if run != "failed", !hasOpenPlan, background.contains(where: \.holdsThread) { return .watching }
        return run == "waiting" ? .working : .idle
    }
}
