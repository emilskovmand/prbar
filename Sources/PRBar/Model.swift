import Foundation

struct PullRequest: Equatable {
    let repo: String
    let number: Int
    let title: String
    let url: URL
    let isDraft: Bool
    let headRef: String
    let reviewDecision: String?   // APPROVED, CHANGES_REQUESTED, REVIEW_REQUIRED
    let mergeable: String         // MERGEABLE, CONFLICTING, UNKNOWN
    let unresolvedThreads: Int
    let checksPassed: Int
    let checksFailed: Int
    let checksPending: Int
    var author = ""
    var createdAt: Date? = nil
    var lastCommitAt: Date? = nil
    var mergedAt: Date? = nil
    /// The commit the PR's branch points at.
    var headSha: String? = nil

    enum CI { case passing, failing, pending, none }

    var ci: CI {
        if checksFailed > 0 { return .failing }
        if checksPending > 0 { return .pending }
        if checksPassed > 0 { return .passing }
        return .none
    }

    var key: String { "\(repo)#\(number)" }
}

/// Someone else's PR in your review queue.
struct ReviewPR: Identifiable, Equatable {
    let pr: PullRequest
    /// When your review was last requested.
    let requestedAt: Date?
    /// Your latest review: APPROVED, CHANGES_REQUESTED, COMMENTED…
    let myReview: String?
    let myReviewAt: Date?
    /// The commit your latest review was on.
    var myReviewCommit: String? = nil

    var id: String { pr.key }

    /// The branch moved on from the commit you reviewed. A commit's date is when it was written, not
    /// pushed, so a rebase or an old commit pushed after your review only shows by its id; the dates
    /// are the fallback when GitHub doesn't say which commit the review was on.
    var hasNewCommits: Bool {
        if let reviewed = myReviewCommit, let head = pr.headSha { return reviewed != head }
        guard let commit = pr.lastCommitAt, let review = myReviewAt else { return false }
        return commit > review
    }
}

enum AgentState: Int, Comparable {
    case needsYou = 0, working, watching, idle

    static func < (a: AgentState, b: AgentState) -> Bool { a.rawValue < b.rawValue }
}

struct Agent: Equatable {
    enum Kind { case local, cloud, codex, t3, antigravity }

    let id: String
    var kind: Kind
    var source: String         // shown in the panel: CLI, Desktop, VS Code, Codex, T3 Code, Antigravity, Cloud
    let name: String
    let state: AgentState
    let detail: String?        // last prompt / turn summary
    let lastActivity: Date?
    // Linking hints, strongest first.
    let prRepo: String?
    let prNumber: Int?
    let branches: [String]
    let ticket: String?        // e.g. "bli-1637"
    var openURL: URL?
    let resumeCommand: String?
    // Used to open the chat: a running local session is focused in its terminal tab,
    // an ended one is resumed in a new iTerm tab (or Terminal window).
    var running = true
    var cwd: String? = nil
    var worktree: String? = nil     // the git worktree folder the agent works in, e.g. "bli-1599"
    var tty: String? = nil          // e.g. /dev/ttys002
    var hostApp: URL? = nil         // the app the session runs in (iTerm, Terminal, Cursor, Claude…)
    var searchTitle: String? = nil  // Antigravity: the title its conversation search finds the chat by
    var hasCodeChanges = false      // files it edited are uncommitted, or its worktree has unpushed commits
    /// Subagents worth drawing: the running ones, the ones that just finished, and their parents.
    var subagents: [Subagent] = []
    var finishedSubagents = 0       // every subagent of the session that isn't running any more

    var runningSubagents: Int { subagents.filter(\.running).count }

    /// The same session as T3 Code runs it: it opens at its T3 thread instead of a terminal.
    func hostedByT3(at url: URL) -> Agent {
        var agent = self
        agent.kind = .t3
        agent.source = "T3 Code"
        agent.openURL = url
        return agent
    }
}

/// An agent started by another agent (Claude Code's Agent tool, or a skill that runs in a fork).
struct Subagent: Identifiable, Equatable {
    let id: String
    /// The subagent that started it; nil when the main agent did.
    let parentID: String?
    let name: String
    let type: String?               // "Explore", "fork"…; nil for the general-purpose default
    let running: Bool
    let startedAt: Date?
    let lastActivity: Date?
    /// Running, but waiting for a shell command it started to finish.
    var watching = false

    var activity: Activity { !running ? .none : watching ? .watching : .working }

    /// How busy a link in the diagram is; the busiest subagent along it decides.
    enum Activity: Int, Comparable {
        case none, watching, working
        static func < (a: Activity, b: Activity) -> Bool { a.rawValue < b.rawValue }
    }
}

/// Pulls a Linear-style ticket id ("bli-1637") out of a branch, path or title, skipping words that
/// only look like one ("utf-8", "sha-256", "iso-8601").
func ticketID(in text: String) -> String? {
    let pattern = #"(?i)(?<![a-z0-9])([a-z]{2,6})-(\d{2,6})(?![a-z0-9])"#
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
    for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
        guard let whole = Range(match.range, in: text), let prefix = Range(match.range(at: 1), in: text) else { continue }
        if notTicketPrefixes.contains(text[prefix].lowercased()) { continue }
        return text[whole].lowercased()
    }
    return nil
}

private let notTicketPrefixes: Set<String> = ["utf", "ucs", "sha", "iso", "rfc", "ipv", "http", "win", "es", "ecma", "md", "aes", "rsa", "cve"]

/// The folder name of the linked git worktree that `path` is in ("…/.claude/worktrees/bli-1599" → "bli-1599"),
/// or nil in a main checkout or outside git. A worktree's `.git` is a file pointing into the main
/// checkout's `.git/worktrees/`; a submodule's `.git` file points into `.git/modules/` instead.
func worktreeName(containing path: String) -> String? {
    var dir = URL(fileURLWithPath: path).standardizedFileURL
    while dir.path != "/" {
        let git = dir.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: git.path, isDirectory: &isDir) {
            guard !isDir.boolValue, let link = try? String(contentsOf: git, encoding: .utf8),
                  link.contains("/worktrees/") else { return nil }
            return dir.lastPathComponent
        }
        dir.deleteLastPathComponent()
    }
    return nil
}

/// The root of the git checkout (main or worktree) that `path` is in, whether or not the file still exists.
func gitCheckoutRoot(containing path: String) -> String? {
    var dir = URL(fileURLWithPath: path).standardizedFileURL.deletingLastPathComponent()
    while dir.path != "/" {
        if FileManager.default.fileExists(atPath: dir.appendingPathComponent(".git").path) { return dir.path }
        dir.deleteLastPathComponent()
    }
    return nil
}

func relativeTime(_ date: Date?) -> String {
    guard let date else { return "" }
    let s = Int(-date.timeIntervalSinceNow)
    switch s {
    case ..<60: return "\(max(s, 0))s"
    case ..<3600: return "\(s / 60)m"
    case ..<86400: return "\(s / 3600)h"
    default: return "\(s / 86400)d"
    }
}

/// "Oct 24", with the year when it isn't this year.
func shortDate(_ date: Date?) -> String {
    guard let date else { return "" }
    let thisYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
    return date.formatted(thisYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
}

let isoFormatter: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()

/// GitHub's dates have no fractional seconds ("2026-10-21T10:24:41Z"), which `isoFormatter` rejects.
let wholeSecondsISOFormatter = ISO8601DateFormatter()

func parseISO(_ s: String?) -> Date? {
    guard let s else { return nil }
    if let d = isoFormatter.date(from: s) ?? wholeSecondsISOFormatter.date(from: s) { return d }
    // The cloud API uses microsecond precision, which ISO8601DateFormatter rejects.
    let trimmed = s.replacingOccurrences(of: #"(\.\d{3})\d+"#, with: "$1", options: .regularExpression)
    return isoFormatter.date(from: trimmed)
}

/// How long to wait before polling a source again: its usual interval while it works, and after
/// failures a delay that starts at `retry` and doubles up to `maxDelay`.
struct Backoff {
    let interval: TimeInterval
    let retry: TimeInterval
    let maxDelay: TimeInterval
    private(set) var failures = 0

    init(interval: TimeInterval, retry: TimeInterval, maxDelay: TimeInterval) {
        self.interval = interval
        self.retry = retry
        self.maxDelay = maxDelay
    }

    var delay: TimeInterval {
        guard failures > 0 else { return interval }
        return min(maxDelay, retry * pow(2, Double(min(failures - 1, 16))))
    }

    mutating func succeeded() { failures = 0 }
    mutating func failed() { failures += 1 }
}
