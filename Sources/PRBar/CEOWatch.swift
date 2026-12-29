import Foundation
import PRBarCore

/// Which agents stopped since the CEO last looked: they wait on you, or finished their turn. Only agents
/// in T3 Code, the ones the CEO can reach. An agent that goes on before the CEO got to it drops out.
struct CEOWatch: Codable, Equatable {
    enum Stop: String, Codable { case needsYou, finished }

    /// By agent id.
    private(set) var stopped: [String: Stop] = [:]
    /// When the first of them stopped.
    private(set) var since: Date?
    private var states: [String: AgentState] = [:]
    /// Agents the CEO is being asked about. They count as stopped again if PRBar quits before that's done.
    private(set) var asking: [String: Stop] = [:]

    mutating func update(_ agents: [Agent], now: Date = Date()) {
        var current: [String: AgentState] = [:]
        for agent in agents where agent.kind == .t3 && agent.id.hasPrefix("t3:") { current[agent.id] = agent.state }
        // T3 Code hasn't been read yet, or couldn't be for a moment. That doesn't mean that every agent is gone.
        guard !current.isEmpty else { return }
        for (id, state) in current {
            // Whatever is already true when PRBar starts, or when an agent first shows up, stays quiet.
            guard let before = states[id], before != state else { continue }
            switch state {
            case .needsYou: stopped[id] = .needsYou
            case .idle where before == .working || before == .watching: stopped[id] = .finished
            case .idle, .working, .watching: stopped[id] = nil
            }
        }
        // Settled, archived or deleted.
        stopped = stopped.filter { current[$0.key] != nil }
        states = current
        since = stopped.isEmpty ? nil : since ?? now
    }

    /// Hands over the agents that stopped, to start collecting again. `asked` says when they're done with.
    mutating func take() -> [String: Stop] {
        defer {
            asking = stopped
            stopped = [:]
            since = nil
        }
        return stopped
    }

    mutating func asked() { asking = [:] }

    /// Leaves out the agents nobody asks the CEO about.
    mutating func drop(except keeps: (String) -> Bool) {
        stopped = stopped.filter { keeps($0.key) }
        if stopped.isEmpty { since = nil }
    }

    /// Picks up where PRBar left off when it quit: what it was collecting or asking about still counts, and
    /// so does what stopped in the meantime.
    mutating func resume(now: Date = Date()) {
        stopped.merge(asking) { newer, _ in newer }
        asking = [:]
        since = stopped.isEmpty ? nil : since ?? now
    }

    /// Gives back agents the CEO couldn't be asked about, unless they went on or stopped anew meanwhile.
    mutating func putBack(_ agents: [String: Stop], now: Date = Date()) {
        for (id, stop) in agents where stopped[id] == nil && hasStopped(id) { stopped[id] = stop }
        asking = [:]
        since = stopped.isEmpty ? nil : since ?? now
    }

    func hasStopped(_ id: String) -> Bool { states[id] == .needsYou || states[id] == .idle }
}
