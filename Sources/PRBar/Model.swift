import Foundation

struct PullRequest {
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
struct ReviewPR: Identifiable {
    let pr: PullRequest
    /// When your review was last requested.
    let requestedAt: Date?
    /// Your latest review: APPROVED, CHANGES_REQUESTED, COMMENTED…
    let myReview: String?
    let myReviewAt: Date?

    var id: String { pr.key }

    var hasNewCommits: Bool {
        guard let commit = pr.lastCommitAt, let review = myReviewAt else { return false }
        return commit > review
    }
}

enum AgentState: Int, Comparable {
    case needsYou = 0, working, watching, idle

    static func < (a: AgentState, b: AgentState) -> Bool { a.rawValue < b.rawValue }
}

struct Agent {
    enum Kind { case local, cloud, codex, t3, antigravity }

    let id: String
    let kind: Kind
    let source: String         // shown in the panel: CLI, Desktop, VS Code, Codex, T3 Code, Antigravity, Cloud
    let name: String
    let state: AgentState
    let detail: String?        // last prompt / turn summary
    let lastActivity: Date?
    // Linking hints, strongest first.
    let prRepo: String?
    let prNumber: Int?
    let branches: [String]
    let ticket: String?        // e.g. "bli-1637"
    let openURL: URL?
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
}

/// An agent started by another agent (Claude Code's Agent tool, or a skill that runs in a fork).
struct Subagent: Identifiable {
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

/// Pulls a Linear-style ticket id ("bli-1637") out of a branch, path or title.
func ticketID(in text: String) -> String? {
    guard let r = text.range(of: #"(?i)\b[a-z]{2,6}-\d{2,6}\b"#, options: .regularExpression) else { return nil }
    return text[r].lowercased()
}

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
