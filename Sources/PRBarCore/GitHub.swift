import Foundation

/// Fetches the viewer's open and recently merged PRs and review queue across all repos with `gh api graphql`.
enum GitHub {
    /// The fields every PR row needs, shared by your own PRs and the review queue.
    private static let fields = """
    fragment pr on PullRequest {
      number title url isDraft headRefName headRefOid reviewDecision mergeable createdAt
      author { login }
      repository { nameWithOwner }
      reviewThreads(first: 100) { nodes { isResolved } }
      commits(last: 1) { nodes { commit { committedDate statusCheckRollup { contexts(first: 100) { nodes {
        __typename
        ... on CheckRun { name status conclusion startedAt checkSuite { workflowRun { workflow { name } } } }
        ... on StatusContext { state }
      } } } } } }
    }
    """

    private static let query = """
    query { viewer {
      open: pullRequests(states: OPEN, first: 50, orderBy: {field: UPDATED_AT, direction: DESC}) { nodes { ...pr } }
      merged: pullRequests(states: MERGED, first: 20, orderBy: {field: UPDATED_AT, direction: DESC}) { nodes { ...pr mergedAt } }
    } }
    \(fields)
    """

    /// How long a merged PR stays in "Recently merged".
    static let mergedWindow: TimeInterval = 3 * 86400

    /// Other people's PRs: the ones asking for your review, and the ones you reviewed that got new commits since.
    private static let reviewQuery = """
    query {
      viewer { login }
      requested: search(query: "is:pr is:open archived:false draft:false review-requested:@me", type: ISSUE, first: 30) { nodes { ...pr ...review } }
      reviewed: search(query: "is:pr is:open archived:false draft:false reviewed-by:@me -author:@me", type: ISSUE, first: 30) { nodes { ...pr ...review } }
    }
    fragment review on PullRequest {
      timelineItems(itemTypes: [REVIEW_REQUESTED_EVENT], last: 1) { nodes { ... on ReviewRequestedEvent { createdAt } } }
      latestReviews(first: 30) { nodes { author { login } state submittedAt commit { oid } } }
    }
    \(fields)
    """

    /// Your open PRs, and the ones merged within `mergedWindow`, newest merge first.
    static func fetchMyPRs() throws -> (open: [PullRequest], merged: [PullRequest]) {
        let data = try Shell.run(["gh", "api", "graphql", "-f", "query=\(query)"])
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let viewer = (root["data"] as? [String: Any])?["viewer"] as? [String: Any],
              let open = (viewer["open"] as? [String: Any])?["nodes"] as? [[String: Any]]
        else { throw Shell.Failure(description: "unexpected GitHub response") }
        let merged = ((viewer["merged"] as? [String: Any])?["nodes"] as? [[String: Any]]) ?? []
        return (
            open.compactMap(pullRequest),
            // Sorted by last update, which a comment after the merge also bumps, so re-sort by the merge.
            merged.compactMap(pullRequest)
                .filter { $0.mergedAt.map { -$0.timeIntervalSinceNow < mergedWindow } ?? false }
                .sorted { $0.mergedAt! > $1.mergedAt! }
        )
    }

    static func fetchReviewQueue() throws -> (requested: [ReviewPR], updated: [ReviewPR]) {
        let data = try Shell.run(["gh", "api", "graphql", "-f", "query=\(reviewQuery)"])
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = root["data"] as? [String: Any],
              let login = (d["viewer"] as? [String: Any])?["login"] as? String
        else { throw Shell.Failure(description: "unexpected GitHub response") }

        func nodes(_ key: String) -> [[String: Any]] {
            ((d[key] as? [String: Any])?["nodes"] as? [[String: Any]]) ?? []
        }
        func reviewPR(_ n: [String: Any]) -> ReviewPR? {
            guard let pr = pullRequest(n) else { return nil }
            let requests = ((n["timelineItems"] as? [String: Any])?["nodes"] as? [[String: Any]]) ?? []
            let reviews = ((n["latestReviews"] as? [String: Any])?["nodes"] as? [[String: Any]]) ?? []
            let mine = reviews.first { ($0["author"] as? [String: Any])?["login"] as? String == login }
            return ReviewPR(
                pr: pr,
                requestedAt: parseISO(requests.last?["createdAt"] as? String),
                myReview: mine?["state"] as? String,
                myReviewAt: parseISO(mine?["submittedAt"] as? String),
                myReviewCommit: (mine?["commit"] as? [String: Any])?["oid"] as? String
            )
        }

        return sortedReviewQueue(requested: nodes("requested").compactMap(reviewPR),
                                 reviewed: nodes("reviewed").compactMap(reviewPR))
    }

    /// Search results come in relevance order, which shuffles between polls. Requests are listed
    /// longest waiting first, and updated PRs newest commit first; a PR in both is a request.
    static func sortedReviewQueue(requested: [ReviewPR], reviewed: [ReviewPR]) -> (requested: [ReviewPR], updated: [ReviewPR]) {
        let requestedKeys = Set(requested.map(\.pr.key))
        let updated = reviewed.filter { !requestedKeys.contains($0.pr.key) && $0.hasNewCommits }
        func ordered(_ a: Date?, _ b: Date?, _ ka: String, _ kb: String, newestFirst: Bool) -> Bool {
            switch (a, b) {
            case let (a?, b?) where a != b: return newestFirst ? a > b : a < b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return ka < kb
            }
        }
        return (
            requested.sorted { ordered($0.requestedAt, $1.requestedAt, $0.pr.key, $1.pr.key, newestFirst: false) },
            updated.sorted { ordered($0.pr.lastCommitAt, $1.pr.lastCommitAt, $0.pr.key, $1.pr.key, newestFirst: true) }
        )
    }

    #if os(macOS)
    static let installHint = "Install it with `brew install gh`."
    #elseif os(Windows)
    static let installHint = "Install it with `winget install --id GitHub.cli`."
    #else
    static let installHint = "See https://cli.github.com for how to install it."
    #endif

    /// A short, fixable message for the panel instead of `gh`'s raw output.
    static func describe(_ error: Error) -> String {
        let text = "\(error)"
        let lower = text.lowercased()
        if (error as? Shell.Failure)?.status == 127 || (lower.contains("no such file or directory") && lower.contains("gh")) {
            return "gh isn't installed. \(installHint)"
        }
        if lower.contains("gh auth login") || lower.contains("not logged into") || lower.contains("http 401") || lower.contains("bad credentials") {
            return "gh isn't logged in. Run `gh auth login`."
        }
        if lower.contains("rate limit") { return "GitHub's rate limit is used up; retrying shortly." }
        if lower.contains("error connecting") || lower.contains("could not resolve") || lower.contains("timed out")
            || lower.contains("network is unreachable") || lower.contains("offline") {
            return "Can't reach GitHub (offline?); retrying."
        }
        return text
    }

    static func pullRequest(_ n: [String: Any]) -> PullRequest? {
        guard let number = n["number"] as? Int,
              let urlString = n["url"] as? String, let url = URL(string: urlString) else { return nil }

        let threads = ((n["reviewThreads"] as? [String: Any])?["nodes"] as? [[String: Any]]) ?? []
        let commit = (((n["commits"] as? [String: Any])?["nodes"] as? [[String: Any]])?.first?["commit"]) as? [String: Any]
        let rollup = commit?["statusCheckRollup"] as? [String: Any]
        let contexts = ((rollup?["contexts"] as? [String: Any])?["nodes"] as? [[String: Any]]) ?? []

        // A re-run or a newer run of the same workflow leaves the older check runs in the rollup, often
        // CANCELLED by concurrency. Count only the newest run of each workflow job.
        var newestRun: [String: [String: Any]] = [:]
        var statuses: [[String: Any]] = []
        for c in contexts {
            guard c["__typename"] as? String == "CheckRun" else { statuses.append(c); continue }
            let workflow = ((((c["checkSuite"] as? [String: Any])?["workflowRun"] as? [String: Any])?["workflow"]
                as? [String: Any])?["name"] as? String) ?? ""
            let key = workflow + "\u{0}" + (c["name"] as? String ?? "")
            // ISO 8601 timestamps sort as strings; a run that hasn't started yet is the newest.
            let started = { (run: [String: Any]) in run["startedAt"] as? String ?? "~" }
            if let existing = newestRun[key], started(existing) >= started(c) { continue }
            newestRun[key] = c
        }

        var passed = 0, failed = 0, pending = 0
        for c in Array(newestRun.values) + statuses {
            if c["__typename"] as? String == "CheckRun" {
                if c["status"] as? String != "COMPLETED" { pending += 1; continue }
                switch c["conclusion"] as? String {
                case "SUCCESS", "SKIPPED", "NEUTRAL": passed += 1
                case "FAILURE", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE": failed += 1
                default: pending += 1
                }
            } else {
                switch c["state"] as? String {
                case "SUCCESS": passed += 1
                case "FAILURE", "ERROR": failed += 1
                default: pending += 1
                }
            }
        }

        return PullRequest(
            repo: (n["repository"] as? [String: Any])?["nameWithOwner"] as? String ?? "",
            number: number,
            title: n["title"] as? String ?? "",
            url: url,
            isDraft: n["isDraft"] as? Bool ?? false,
            headRef: n["headRefName"] as? String ?? "",
            reviewDecision: n["reviewDecision"] as? String,
            mergeable: n["mergeable"] as? String ?? "UNKNOWN",
            unresolvedThreads: threads.filter { ($0["isResolved"] as? Bool) == false }.count,
            checksPassed: passed,
            checksFailed: failed,
            checksPending: pending,
            author: (n["author"] as? [String: Any])?["login"] as? String ?? "",
            createdAt: parseISO(n["createdAt"] as? String),
            lastCommitAt: parseISO(commit?["committedDate"] as? String),
            mergedAt: parseISO(n["mergedAt"] as? String),
            headSha: n["headRefOid"] as? String
        )
    }
}
