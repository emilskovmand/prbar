import Foundation
import PRBarCore

/// What the CEO does about the before and after of agents' work: it knows what there is, and asks for what's missing.
extension CEO {
    func startProofs() {
        proofs.send = { [weak self] thread, message, done in self?.askAgent(thread, message, done) }
        proofs.start()
    }

    /// What the CEO hears about the proof of a thread's work.
    static func proofLines(of thread: String, _ proofs: ProofStore, canAsk: Bool) -> [String] {
        proofs.slots(of: thread).compactMap { slot in
            let what = slot.pr.map { "of #\($0.number)" } ?? "of its work"
            if let proof = slot.proof {
                if slot.pr?.isOpen == false { return nil }
                return "  Before and after \(what), which PRBar shows with your part: \(proof.summary)"
            }
            if !canAsk { return "  No before and after \(what)." }
            return proofs.canCEOAsk(slot) ? "  No before and after \(what) yet, and the agent wasn't asked for it."
                : "  No before and after \(what), although the agent was asked for it. Say so if you ask the user for a go-ahead."
        }
    }

    /// For the CEO's own chat: which open threads have something to show.
    func proofNote() -> String? {
        let lines = agents.keys.filter { $0.hasPrefix("t3:") }.sorted().flatMap { id -> [String] in
            let thread = String(id.dropFirst(3))
            let lines = Self.proofLines(of: thread, proofs, canAsk: false)
            return lines.isEmpty ? [] : ["- [\(agents[id]?.agent.name ?? "")](thread:\(thread))"] + lines
        }
        guard !lines.isEmpty else { return nil }
        return "[From PRBar, not the user: the before and after of the open threads' work\n\(lines.joined(separator: "\n"))]"
    }

    /// Asks an agent for what the CEO misses. Says whether that can still be done; `failed` is called when it didn't reach the agent.
    @discardableResult func askForProof(of thread: String, failed: @escaping (String) -> Void = { _ in }) -> Bool {
        let slots = proofs.slots(of: thread)
        // Without a pull request or a proof there's no slot yet, though the work may be done.
        let missing = slots.isEmpty ? ProofStore.Slot(thread: thread, pr: nil, proof: nil) : slots.first(where: proofs.canCEOAsk)
        guard let missing, proofs.canCEOAsk(missing) else { return false }
        proofs.ask(missing, byCEO: true) { problem in if let problem { failed(problem) } }
        return true
    }

    /// After a look: asks the agents whose work has nothing to show yet, and tells you about them when that can't be done.
    func askForProofs(_ threads: [String], about watched: [CEONews.Watched]) -> [CEONews.Part] {
        threads.compactMap { thread in
            guard let about = watched.first(where: { $0.threadID == thread }) else { return nil }
            func part(_ why: String) -> CEONews.Part { .init(text: "It says its work is ready, but there's no before and after to show you. \(why)", about: [about]) }
            let asked = askForProof(of: thread) { [weak self] problem in
                guard let self else { return }
                let part = part("PRBar couldn't ask for it: \(problem)")
                self.message = CEONews(parts: (self.message?.parts ?? []) + [part])
                self.deliver()
            }
            return asked ? nil : part("The agent was asked for it once already.")
        }
    }
}
