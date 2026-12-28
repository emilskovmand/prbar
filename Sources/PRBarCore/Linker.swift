import Foundation

/// Decides which PR an agent works on. A link only counts when it points at exactly one PR, so a
/// guess never puts an agent on someone else's work.
enum Linker {
    static func match(_ agent: Agent, in prs: [PullRequest], ticket: (String) -> String? = ticketID(in:)) -> PullRequest? {
        // 1. The PR the session itself opened or linked. Without its repo, the number has to be unique.
        if let n = agent.prNumber {
            let sameNumber = prs.filter { pr in
                pr.number == n && agent.prRepo.map { pr.repo.caseInsensitiveCompare($0) == .orderedSame } ?? true
            }
            if sameNumber.count == 1 { return sameNumber[0] }
        }
        // 2. The branch its worktree has checked out.
        let byBranch = prs.filter { agent.branches.contains($0.headRef) }
        if byBranch.count == 1 { return byBranch[0] }
        // 3. The ticket id in its folder, branch or title. Several PRs on one ticket (a stack) are told
        //    apart by the worktree, whose name is usually the branch's.
        guard let t = agent.ticket else { return nil }
        let byTicket = prs.filter { ticket($0.headRef) == t }
        if byTicket.count == 1 { return byTicket[0] }
        if let worktree = agent.worktree?.lowercased() {
            let inWorktree = byTicket.filter { $0.headRef.lowercased().hasSuffix(worktree) }
            if inWorktree.count == 1 { return inWorktree[0] }
        }
        return nil
    }
}
