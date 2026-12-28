import Foundation
@testable import PRBarCore

func makePR(_ number: Int, repo: String = "acme/shop", branch: String? = nil, draft: Bool = false,
            review: String? = nil, mergeable: String = "MERGEABLE", threads: Int = 0, passed: Int = 1,
            failed: Int = 0, pending: Int = 0, lastCommitAt: Date? = nil, headSha: String? = nil) -> PullRequest {
    PullRequest(repo: repo, number: number, title: "PR \(number)", url: URL(string: "https://github.com/\(repo)/pull/\(number)")!,
                isDraft: draft, headRef: branch ?? "branch-\(number)", reviewDecision: review, mergeable: mergeable,
                unresolvedThreads: threads, checksPassed: passed, checksFailed: failed, checksPending: pending,
                lastCommitAt: lastCommitAt, headSha: headSha)
}

func makeAgent(_ id: String = "a", name: String? = nil, kind: Agent.Kind = .local, state: AgentState = .idle, prRepo: String? = nil,
               prNumber: Int? = nil, branches: [String] = [], ticket: String? = nil, worktree: String? = nil,
               lastActivity: Date? = nil) -> Agent {
    Agent(id: id, kind: kind, source: "CLI", name: name ?? id, state: state, detail: nil, lastActivity: lastActivity,
          prRepo: prRepo, prNumber: prNumber, branches: branches, ticket: ticket, openURL: nil, resumeCommand: nil,
          worktree: worktree)
}

/// A folder that removes itself.
final class TemporaryDirectory {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("prbar-tests-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}
