import Foundation

/// Tells what changed that needs you: an agent starts waiting on you (or finishes), one of your PRs
/// starts failing CI or gets conflicts, a review lands on your PR, or someone requests your review.
/// Whatever is already true at the start, or when a PR or agent first shows up, isn't a change.
package final class Changes {
    package enum Kind: String, CaseIterable, Identifiable, Encodable {
        case agentNeedsYou, agentFinished, prBroken, prReviewed, reviewRequested

        package var id: String { rawValue }
        /// Agents finish turns all day, so that one is opt-in.
        package var defaultOn: Bool { self != .agentFinished }
    }

    package struct Change: Encodable, Equatable {
        package let kind: Kind
        /// The same for later changes to the same thing, whose notification this one replaces.
        package let id: String
        package let title, subtitle, body: String
        /// The id of the agent it is about, if it's about one.
        package var agent: String? = nil
        package let url: String?
    }

    /// What the last update saw; nil until that source has loaded once, so startup stays quiet.
    private var agentStates: [String: AgentState] = [:]
    private var prs: [String: PullRequest]?
    /// Each PR's last known MERGEABLE or CONFLICTING, by key.
    private var mergeable: [String: String] = [:]
    private var requested: Set<String>?

    package init() {}

    /// Called after every store update; compares against the previous one.
    package func update(_ store: Store) -> [Change] {
        var changes = agentChanges(store)
        if store.githubUpdated != nil { changes += prChanges(store) }
        if store.githubUpdated != nil, store.reviewError == nil { changes += reviewRequests(store) }
        return changes
    }

    private func agentChanges(_ store: Store) -> [Change] {
        var states: [String: AgentState] = [:]
        var changes: [Change] = []
        for linked in store.agents {
            let agent = linked.agent
            states[agent.id] = agent.state
            guard let old = agentStates[agent.id], old != agent.state else { continue }
            let context = linked.pr.map { "#\($0.number) \(cleanTitle($0.title))" } ?? agent.source
            func add(_ kind: Kind, _ title: String) {
                changes.append(Change(kind: kind, id: "agent-\(agent.id)", title: title, subtitle: context,
                                      body: agent.name, agent: agent.id, url: linked.pr?.url.absoluteString))
            }
            if agent.state == .needsYou {
                add(.agentNeedsYou, "Agent needs you")
            } else if old == .working || old == .watching, agent.state == .idle {
                add(.agentFinished, "Agent finished")
            }
        }
        agentStates = states
        return changes
    }

    private func prChanges(_ store: Store) -> [Change] {
        // What the panel lists, so a PR from another computer stays quiet here.
        let listed = (store.ready + store.drafts).map(\.pr)
        let now = Dictionary(listed.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let knownBefore = mergeable
        // GitHub answers UNKNOWN while it recomputes mergeability (e.g. on the first query in a while),
        // so keep the last known answer, or a long-conflicting PR "gets" conflicts again on every launch.
        mergeable = now.compactMapValues { $0.mergeable == "UNKNOWN" ? knownBefore[$0.key] : $0.mergeable }
        defer { prs = now }
        guard let before = prs else { return [] }

        var changes: [Change] = []
        for pr in listed {
            guard let old = before[pr.key] else { continue }
            func add(_ kind: Kind, id: String, _ title: String) {
                changes.append(Change(kind: kind, id: "\(id)-\(pr.key)", title: title, subtitle: Self.shortName(pr),
                                      body: cleanTitle(pr.title), url: pr.url.absoluteString))
            }

            var broken: [String] = []
            if pr.ci == .failing, old.ci != .failing {
                broken.append(pr.checksFailed == 1 ? "1 check failing" : "\(pr.checksFailed) checks failing")
            }
            if pr.mergeable == "CONFLICTING", knownBefore[pr.key] == "MERGEABLE" { broken.append("Merge conflicts") }
            if !broken.isEmpty { add(.prBroken, id: "broken", broken.joined(separator: ", ")) }

            if pr.reviewDecision != old.reviewDecision {
                switch pr.reviewDecision {
                case "APPROVED": add(.prReviewed, id: "review", "Approved")
                case "CHANGES_REQUESTED": add(.prReviewed, id: "review", "Changes requested")
                default: break
                }
            }
        }
        return changes
    }

    private func reviewRequests(_ store: Store) -> [Change] {
        let now = Set(store.reviewRequested.map(\.id))
        defer { requested = now }
        guard let before = requested else { return [] }
        return store.reviewRequested.filter { !before.contains($0.id) }.map { review in
            Change(kind: .reviewRequested, id: "requested-\(review.pr.key)", title: "Review requested by @\(review.pr.author)",
                   subtitle: Self.shortName(review.pr), body: cleanTitle(review.pr.title), url: review.pr.url.absoluteString)
        }
    }

    /// "shop#12"
    private static func shortName(_ pr: PullRequest) -> String {
        "\(pr.repo.split(separator: "/").last ?? "")#\(pr.number)"
    }
}
