import Foundation

/// What the panel shows, as JSON for an interface that isn't written in Swift. PRs that are only
/// referred to, such as the one an agent is on, are given by their key ("owner/name#12").
package struct Snapshot: Encodable {
    struct PR: Encodable {
        let key, repo, title, url, author, headRef, ci, mergeable: String
        /// The title without its tags, and the ticket ids that led it.
        let description: String
        let tickets: String?
        let number, unresolvedThreads, checksPassed, checksFailed, checksPending: Int
        let isDraft: Bool
        let reviewDecision: String?
        let createdAt, lastCommitAt, mergedAt: Date?

        init(_ pr: PullRequest) {
            (key, repo, title, url) = (pr.key, pr.repo, pr.title, pr.url.absoluteString)
            (author, headRef, ci, mergeable) = (pr.author, pr.headRef, "\(pr.ci)", pr.mergeable)
            (tickets, description) = splitTitle(pr.title)
            (number, unresolvedThreads) = (pr.number, pr.unresolvedThreads)
            (checksPassed, checksFailed, checksPending) = (pr.checksPassed, pr.checksFailed, pr.checksPending)
            (isDraft, reviewDecision) = (pr.isDraft, pr.reviewDecision)
            (createdAt, lastCommitAt, mergedAt) = (pr.createdAt, pr.lastCommitAt, pr.mergedAt)
        }
    }

    struct Review: Encodable {
        let pr: PR
        let requestedAt, myReviewAt: Date?
        let myReview: String?

        init(_ review: ReviewPR) {
            pr = PR(review.pr)
            (requestedAt, myReviewAt, myReview) = (review.requestedAt, review.myReviewAt, review.myReview)
        }
    }

    struct Sub: Encodable {
        let id, name, activity: String
        let parentID, type: String?
        let startedAt, lastActivity: Date?

        init(_ sub: Subagent) {
            (id, name, activity) = (sub.id, sub.name, !sub.running ? "none" : sub.watching ? "watching" : "working")
            (parentID, type) = (sub.parentID, sub.type)
            (startedAt, lastActivity) = (sub.startedAt, sub.lastActivity)
        }
    }

    struct Chat: Encodable {
        let id, kind, source, name, state: String
        let detail, pr, url, resumeCommand, cwd, worktree: String?
        let lastActivity: Date?
        let running, hasCodeChanges: Bool
        let subagents: [Sub]
        let finishedSubagents: Int

        init(_ agent: Agent, pr: PullRequest?) {
            (id, kind, source, name, state) = (agent.id, "\(agent.kind)", agent.source, agent.name, "\(agent.state)")
            (detail, self.pr, url) = (agent.detail, pr?.key, agent.openURL?.absoluteString)
            (resumeCommand, cwd, worktree) = (agent.resumeCommand, agent.cwd, agent.worktree)
            (lastActivity, running, hasCodeChanges) = (agent.lastActivity, agent.running, agent.hasCodeChanges)
            // Read from a set, so without an order of their own.
            subagents = agent.subagents.sorted { $0.id < $1.id }.map(Sub.init)
            finishedSubagents = agent.finishedSubagents
        }
    }

    struct Row: Encodable {
        let pr: PR
        /// The ids of the agents on it, which are all in `agents`.
        let agents: [String]
        let latestChat: Chat?

        init(_ row: Store.Row) {
            pr = PR(row.pr)
            agents = row.agents.map(\.id)
            latestChat = row.latestChat.map { Chat($0, pr: row.pr) }
        }
    }

    struct Counts: Encodable {
        let needsYou, ready, drafts, failing, agentsRunning, subagentsRunning: Int
    }

    let counts: Counts
    let ready, drafts, merged: [Row]
    let agents: [Chat]
    /// The ids of the agents waiting on you, newest first.
    let yourTurn: [String]
    let reviewRequested, reviewUpdated: [Review]
    let githubError, reviewError: String?
    let githubUpdated: Date?
    let historyLoaded, refreshing: Bool

    init(_ store: Store) {
        let c = store.counts
        counts = Counts(needsYou: c.needsYou, ready: c.ready, drafts: c.drafts, failing: c.failing,
                        agentsRunning: c.agentsRunning, subagentsRunning: c.subagentsRunning)
        (ready, drafts, merged) = (store.ready.map(Row.init), store.drafts.map(Row.init), store.merged.map(Row.init))
        agents = store.agents.map { Chat($0.agent, pr: $0.pr) }
        yourTurn = store.yourTurn.map(\.id)
        (reviewRequested, reviewUpdated) = (store.reviewRequested.map(Review.init), store.reviewUpdated.map(Review.init))
        (githubError, reviewError, githubUpdated) = (store.githubError, store.reviewError, store.githubUpdated)
        (historyLoaded, refreshing) = (store.historyLoaded, store.refreshing)
    }

}

/// What `prbar --watch` prints: one line of JSON with either the whole state or something to notify about.
package struct Report: Encodable {
    var state: Snapshot?
    var notification: Changes.Change?

    package static func state(of store: Store) -> Report { Report(state: Snapshot(store)) }
    package static func notification(_ change: Changes.Change) -> Report { Report(notification: change) }

    /// The same report always gives the same bytes.
    package func line() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self) + Data("\n".utf8)
    }
}
