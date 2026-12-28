import SwiftUI

/// Made-up PRs, agents and review requests for `PRBar --demo-screenshots`, which renders the README images.
enum Demo {
    private static let repo = "acme/shop"

    private static func pr(_ number: Int, _ title: String, draft: Bool = false, review: String? = nil,
                           mergeable: String = "MERGEABLE", threads: Int = 0, passed: Int = 6, failed: Int = 0,
                           pending: Int = 0, author: String = "you", age: TimeInterval = 86400,
                           newCommits: Bool = false, mergedAgo: TimeInterval? = nil) -> PullRequest {
        PullRequest(
            repo: repo, number: number, title: title,
            url: URL(string: "https://github.com/\(repo)/pull/\(number)")!,
            isDraft: draft, headRef: "branch-\(number)", reviewDecision: review, mergeable: mergeable,
            unresolvedThreads: threads, checksPassed: passed, checksFailed: failed, checksPending: pending,
            author: author, createdAt: Date(timeIntervalSinceNow: -age),
            lastCommitAt: Date(timeIntervalSinceNow: newCommits ? -600 : -age),
            mergedAt: mergedAgo.map { Date(timeIntervalSinceNow: -$0) }
        )
    }

    static let prs = [
        pr(412, "Add Apple Pay to checkout", review: "CHANGES_REQUESTED"),
        pr(418, "Fix flaky inventory sync job", mergeable: "CONFLICTING", failed: 1),
        pr(405, "Cache product images at the edge", review: "APPROVED"),
        pr(421, "Upgrade to React 19", pending: 4),
        pr(423, "Gift cards: balance lookup", draft: true),
        pr(399, "Spike: semantic product search", draft: true, mergeable: "CONFLICTING", passed: 3, failed: 2),
    ]

    static let merged = [
        pr(416, "Show delivery estimates on the product page", mergedAgo: 2 * 3600),
        pr(408, "Retry failed webhook deliveries", mergedAgo: 30 * 3600),
    ]

    private static func agent(_ kind: Agent.Kind, _ source: String, _ name: String, _ state: AgentState,
                              ago: TimeInterval, pr: Int?, worktree: String? = nil, edited: Bool = false) -> Agent {
        Agent(id: name, kind: kind, source: source, name: name, state: state, detail: nil,
              lastActivity: Date(timeIntervalSinceNow: -ago), prRepo: pr == nil ? nil : repo, prNumber: pr,
              branches: [], ticket: nil, openURL: nil, resumeCommand: nil, worktree: worktree, hasCodeChanges: edited)
    }

    private static func sub(_ id: String, _ name: String, parent: String? = nil, type: String? = nil,
                            running: Bool, watching: Bool = false, started: TimeInterval, last: TimeInterval = 5) -> Subagent {
        Subagent(id: id, parentID: parent, name: name, type: type, running: running,
                 startedAt: Date(timeIntervalSinceNow: -started), lastActivity: Date(timeIntervalSinceNow: -last),
                 watching: watching)
    }

    private static let syncAgent: Agent = {
        var a = agent(.t3, "T3 Code", "Fix flaky inventory sync", .working, ago: 12, pr: 418, worktree: "inventory-sync", edited: true)
        a.subagents = [
            sub("a1", "Find where the sync job retries", type: "Explore", running: false, started: 600, last: 420),
            sub("a2", "Write a regression test for the race", running: true, started: 240),
            sub("a3", "/code-review medium", parent: "a2", running: true, started: 50),
            sub("a4", "Check the queue library's changelog", type: "web-fetch", running: true, started: 30),
        ]
        a.finishedSubagents = 3
        return a
    }()

    private static let giftCardAgent: Agent = {
        var a = agent(.local, "Desktop", "Gift card balance API", .working, ago: 70, pr: 423, worktree: "gift-cards", edited: true)
        a.subagents = [
            sub("b1", "Work on the balance endpoint", running: true, started: 900),
            sub("b2", "Work on the checkout UI", running: true, watching: true, started: 880),
            sub("b3", "/code-review high", parent: "b1", running: true, started: 120),
        ]
        return a
    }()

    static let localAgents = [
        syncAgent,
        giftCardAgent,
        agent(.t3, "T3 Code", "Apple Pay checkout", .needsYou, ago: 180, pr: 412),
        Agent(id: "t3:review", kind: .t3, source: "T3 Code", name: "Review the sync fix", state: .working, detail: nil,
              lastActivity: Date(timeIntervalSinceNow: -60), prRepo: repo, prNumber: 418, branches: [], ticket: nil,
              openURL: nil, resumeCommand: nil),
        agent(.t3, "T3 Code", "Export orders as CSV", .idle, ago: 90, pr: nil),
        agent(.local, "CLI", "Explain the order state machine", .idle, ago: 5 * 3600, pr: nil),
    ]
    static let codexAgents = [agent(.codex, "Codex", "Edge caching for product images", .idle, ago: 2 * 3600, pr: 405)]

    static let ceoChat: CEO.Chat = {
        let contents: [CEO.Entry.Content] = [
            .you("Get the sync fix merge-ready first. Pause the CSV export until it's in."),
            .action(CEO.Action(kind: .sent, target: "Fix flaky inventory sync")),
            .action(CEO.Action(kind: .stopped, target: "Export orders as CSV")),
            .action(CEO.Action(kind: .started, target: "Review the sync fix")),
            .reply("""
                Done. **Fix flaky inventory sync** now has the merge conflict and the failing check as its next task, \
                and a new thread reviews the fix.

                Apple Pay is waiting on you: should the button go above or below the card form?
                """),
        ]
        var entries = contents.map { CEO.Entry(content: $0) }
        let news = CEO.Entry(content: .reply("**Gift card balance API** finished the checkout page. Look at the screenshot, and tell me if it can go to review."),
                             at: Date(timeIntervalSinceNow: -120), unprompted: true)
        entries.append(news)
        return CEO.Chat(entries: entries, started: ["t3:review"], unread: [news.id])
    }()

    /// What the agents are working on, with drawn screenshots saved in `folder`.
    @MainActor static func work(in folder: URL) throws -> [String: T3Work.Summary] {
        func shot(_ name: String, ago: TimeInterval, _ screen: DemoScreen) throws -> [T3Work.Shot] {
            let file = folder.appendingPathComponent("\(name).png")
            let renderer = ImageRenderer(content: screen)
            renderer.scale = 2
            guard let tiff = renderer.nsImage?.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return [] }
            try png.write(to: file)
            return [T3Work.Shot(path: file.path, at: Date(timeIntervalSinceNow: -ago))]
        }
        return try [
            "Apple Pay checkout": T3Work.Summary(
                shots: shot("checkout", ago: 200, DemoScreen(title: "Checkout", rows: ["Card number", "Expiry date", "Name on card"], button: "Pay $48.00", phone: true)),
                questions: [.init(text: "Should the Apple Pay button go above or below the card form?", options: ["Above", "Below"])]),
            "Gift card balance API": T3Work.Summary(
                shots: shot("gift-card", ago: 45, DemoScreen(title: "Gift card", rows: ["Balance: $25.00", "Expires in 11 months"], button: "Use on this order", phone: false))),
            "Export orders as CSV": T3Work.Summary(
                shots: shot("export", ago: 300, DemoScreen(title: "Orders", rows: ["#1042  Ready to ship", "#1041  Shipped", "#1040  Shipped"], button: "Export CSV", phone: false))),
            "Fix flaky inventory sync": T3Work.Summary(
                latest: "The race is in the retry path: two workers can claim the same batch. Writing a test that reproduces it before I change the lock."),
            "t3:review": T3Work.Summary(latest: "Reading the diff on #418. The lock now covers the retry too, so I'm checking what happens when a worker dies while it holds it."),
        ]
    }

    static let reviewRequested = [
        ReviewPR(pr: pr(431, "Rate-limit the public API", author: "jane-doe", age: 5 * 3600),
                 requestedAt: Date(timeIntervalSinceNow: -3 * 3600), myReview: nil, myReviewAt: nil),
        ReviewPR(pr: pr(427, "Move order emails to the new queue", failed: 1, author: "john-doe", age: 3 * 86400),
                 requestedAt: Date(timeIntervalSinceNow: -26 * 3600), myReview: nil, myReviewAt: nil),
        ReviewPR(pr: pr(433, "Fix typos in the onboarding copy", author: "jane-doe", age: 1800),
                 requestedAt: Date(timeIntervalSinceNow: -1200), myReview: nil, myReviewAt: nil),
    ]
    static let reviewUpdated = [
        ReviewPR(pr: pr(409, "Split the orders service", author: "john-doe", age: 6 * 86400, newCommits: true),
                 requestedAt: nil, myReview: "APPROVED", myReviewAt: Date(timeIntervalSinceNow: -86400)),
        ReviewPR(pr: pr(402, "Dark mode for the dashboard", author: "jane-doe",
                        age: 9 * 86400, newCommits: true),
                 requestedAt: nil, myReview: "CHANGES_REQUESTED", myReviewAt: Date(timeIntervalSinceNow: -2 * 86400)),
    ]
}

/// A made-up app screen that stands in for an agent's screenshot.
struct DemoScreen: View {
    let title: String
    let rows: [String]
    let button: String
    let phone: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 22, weight: .bold))
            ForEach(rows, id: \.self) { row in
                Text(row)
                    .font(.system(size: 13))
                    .foregroundStyle(Color(white: 0.35))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(11)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.95)))
            }
            Spacer(minLength: 0)
            Text(button)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: phone ? .infinity : 180)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color(red: 0.15, green: 0.36, blue: 0.85)))
        }
        .padding(22)
        .frame(width: phone ? 250 : 560, height: phone ? 440 : 340)
        .background(Color.white)
        .foregroundStyle(.black)
    }
}
