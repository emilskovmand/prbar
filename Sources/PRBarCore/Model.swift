import Foundation

package struct PullRequest: Equatable {
    package let repo: String
    package let number: Int
    package let title: String
    package let url: URL
    package let isDraft: Bool
    package let headRef: String
    package let reviewDecision: String?   // APPROVED, CHANGES_REQUESTED, REVIEW_REQUIRED
    package let mergeable: String         // MERGEABLE, CONFLICTING, UNKNOWN
    package let unresolvedThreads: Int
    package let checksPassed: Int
    package let checksFailed: Int
    package let checksPending: Int
    package var author = ""
    package var createdAt: Date? = nil
    package var lastCommitAt: Date? = nil
    package var mergedAt: Date? = nil
    /// The commit the PR's branch points at.
    package var headSha: String? = nil

    package enum CI { case passing, failing, pending, none }

    package var ci: CI {
        if checksFailed > 0 { return .failing }
        if checksPending > 0 { return .pending }
        if checksPassed > 0 { return .passing }
        return .none
    }

    package var key: String { "\(repo)#\(number)" }
}

/// Someone else's PR in your review queue.
package struct ReviewPR: Identifiable, Equatable {
    package let pr: PullRequest
    /// When your review was last requested.
    package let requestedAt: Date?
    /// Your latest review: APPROVED, CHANGES_REQUESTED, COMMENTED…
    package let myReview: String?
    package let myReviewAt: Date?
    /// The commit your latest review was on.
    package var myReviewCommit: String? = nil

    package var id: String { pr.key }

    /// The branch moved on from the commit you reviewed. A commit's date is when it was written, not
    /// pushed, so a rebase or an old commit pushed after your review only shows by its id; the dates
    /// are the fallback when GitHub doesn't say which commit the review was on.
    package var hasNewCommits: Bool {
        if let reviewed = myReviewCommit, let head = pr.headSha { return reviewed != head }
        guard let commit = pr.lastCommitAt, let review = myReviewAt else { return false }
        return commit > review
    }
}

package enum AgentState: Int, Comparable, Codable {
    case needsYou = 0, working, watching, idle

    package static func < (a: AgentState, b: AgentState) -> Bool { a.rawValue < b.rawValue }
}

package struct Agent: Equatable {
    package enum Kind { case local, codex, t3, antigravity }

    /// The `source` of a Claude Code session that a script started through the SDK.
    package static let sdkSource = "SDK"

    package let id: String
    package var kind: Kind
    package var source: String         // shown in the panel: CLI, Desktop, VS Code, Codex, T3 Code, Antigravity
    package let name: String
    package let state: AgentState
    package let detail: String?        // last prompt / turn summary
    package let lastActivity: Date?
    // Linking hints, strongest first.
    package let prRepo: String?
    package let prNumber: Int?
    package let branches: [String]
    package let ticket: String?        // e.g. "bli-1637"
    package var openURL: URL?
    package let resumeCommand: String?
    // Used to open the chat: a running local session is focused in its terminal tab,
    // an ended one is resumed in a new iTerm tab (or Terminal window).
    package var running = true
    package var cwd: String? = nil
    package var worktree: String? = nil     // the git worktree folder the agent works in, e.g. "bli-1599"
    /// The project's name in T3 Code; `projectTitle` has one for every agent.
    package var project: String? = nil
    package var tty: String? = nil          // e.g. /dev/ttys002
    package var hostApp: URL? = nil         // the app the session runs in (iTerm, Terminal, Cursor, Claude…)
    package var searchTitle: String? = nil  // Antigravity: the title its conversation search finds the chat by
    package var hasCodeChanges = false      // files it edited are uncommitted, or its worktree has unpushed commits
    /// Subagents worth showing: the running ones, the ones that just finished, and their parents.
    package var subagents: [Subagent] = []
    package var finishedSubagents = 0       // every subagent of the session that isn't running any more
    /// T3 Code: what goes on, or holds it up, after its turn. What it mostly waits for comes first.
    package var waits: [AgentWait] = []
    /// T3 Code: how its last turn ended.
    package var ending: Ending? = nil

    package enum Ending { case done, failed, stopped }

    /// The project it works on: as T3 Code calls it, or else its repository's or folder's name.
    package var projectTitle: String? { project ?? cwd.map(projectName(of:)) }

    package var runningSubagents: Int { subagents.filter(\.running).count }

    /// Its turn is over, but it goes on by itself once something else is done. T3 Code doesn't count it as
    /// working when that's a pull request whose checks are finished, and neither does PRBar.
    package var isWaiting: Bool { !waits.isEmpty && (state == .watching || state == .idle && ending != .failed) }

    /// "Waiting for #4145", for one that waits.
    package var waitingLabel: String? { isWaiting ? waits.first?.label : nil }

    /// The same session as T3 Code runs it: it opens at its T3 thread instead of a terminal.
    package func hostedByT3(at url: URL) -> Agent {
        var agent = self
        agent.kind = .t3
        agent.source = "T3 Code"
        agent.openURL = url
        return agent
    }
}

/// Something an agent waits for after its turn, or that it keeps an eye on.
package struct AgentWait: Equatable {
    package struct PR: Equatable {
        package let repo: String
        package let number: Int
        package let title: String?
        package let url: URL
        /// The agent opened it itself, so it watches it rather than waits for it.
        package let isOwn: Bool
        /// Open, with its checks passed and nothing against merging it: somebody has to say go.
        package let isReady: Bool
    }

    package enum Kind: Equatable { case pullRequest(PR), job, subagent, thread }

    package let kind: Kind

    package init(_ kind: Kind) { self.kind = kind }

    package var pr: PR? { if case .pullRequest(let pr) = kind { pr } else { nil } }

    package var label: String {
        switch kind {
        case .pullRequest(let pr): "\(pr.isOwn ? "Watching" : "Waiting for") #\(pr.number)"
        case .job: "Waiting for a background job"
        case .subagent: "Waiting for a subagent"
        case .thread: "Waiting for another thread"
        }
    }

    /// Another's pull request holds an agent up the most; its own is only watched for what happens to it.
    var rank: Int {
        switch kind {
        case .pullRequest(let pr): pr.isOwn ? 2 : 0
        case .job, .subagent, .thread: 1
        }
    }
}

/// An agent started by another agent (Claude Code's Agent tool, or a skill that runs in a fork).
package struct Subagent: Identifiable, Equatable {
    package let id: String
    /// The subagent that started it; nil when the main agent did.
    package let parentID: String?
    package let name: String
    package let type: String?               // "Explore", "fork"…; nil for the general-purpose default
    package let running: Bool
    package let startedAt: Date?
    package let lastActivity: Date?
    /// Running, but waiting for a shell command it started to finish.
    package var watching = false
}

/// The folder the CEO's Claude Code session runs in, which is how its session is told from your agents.
package let ceoFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("PRBar/CEO")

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
    for dir in foldersUp(from: URL(fileURLWithPath: path)) {
        let git = dir.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: git.path, isDirectory: &isDir) {
            guard !isDir.boolValue, let link = try? String(contentsOf: git, encoding: .utf8),
                  link.contains("/worktrees/") else { return nil }
            return dir.lastPathComponent
        }
    }
    return nil
}

private let projectNames: NSCache<NSString, NSString> = {
    let names = NSCache<NSString, NSString>()
    names.countLimit = 500
    return names
}()

/// The name of the project a folder belongs to: the main checkout's, also for a worktree of it.
package func projectName(of folder: String) -> String {
    // Asked for on every redraw, and it doesn't change.
    let key = NSString(string: folder)
    if let known = projectNames.object(forKey: key) { return known.description }
    let name = findProjectName(of: folder)
    projectNames.setObject(NSString(string: name), forKey: key)
    return name
}

private func findProjectName(of folder: String) -> String {
    var dir = URL(fileURLWithPath: folder).standardizedFileURL
    while dir.path != "/" {
        let git = dir.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: git.path, isDirectory: &isDir) {
            // A worktree's `.git` is a file: "gitdir: /path/to/main/.git/worktrees/name".
            if !isDir.boolValue, let link = try? String(contentsOf: git, encoding: .utf8), let end = link.range(of: "/.git/worktrees/") {
                return (link[..<end.lowerBound].replacingOccurrences(of: "gitdir: ", with: "") as NSString).lastPathComponent
            }
            return dir.lastPathComponent
        }
        let up = dir.deletingLastPathComponent()
        if up == dir { break }
        dir = up
    }
    return (folder as NSString).lastPathComponent
}

/// The root of the git checkout (main or worktree) that `path` is in, whether or not the file still exists.
func gitCheckoutRoot(containing path: String) -> String? {
    foldersUp(from: URL(fileURLWithPath: path).standardizedFileURL.deletingLastPathComponent())
        .first { FileManager.default.fileExists(atPath: $0.appendingPathComponent(".git").path) }?.path
}

/// `url` and the folders it is in, nearest first, without the root ("/", or "C:/" on Windows).
func foldersUp(from url: URL) -> [URL] {
    #if os(Windows)
    // A URL drops the slash of "C:/", and standardizing "C:" gives the current folder on that drive.
    if url.path.range(of: "^/?[A-Za-z]:/?$", options: .regularExpression) != nil { return [] }
    #endif
    var folders: [URL] = []
    // By hand, because asking a URL for the folder above "C:/Users" doesn't give the drive.
    var path = Substring(url.standardizedFileURL.path)
    while let slash = path.lastIndex(of: "/"), path.index(after: slash) < path.endIndex {
        folders.append(URL(fileURLWithPath: String(path), isDirectory: true))
        path = path[..<slash]
    }
    return folders
}

/// The last part of a path as the agents write it, which on Windows can have either slash.
func folderName(_ path: String) -> String {
    #if os(Windows)
    let parts = path.split { $0 == "/" || $0 == "\\" }
    #else
    let parts = path.split(separator: "/")
    #endif
    return parts.last.map(String.init) ?? ""
}

/// Splits the "[staging] BLI-1873, BLI-1845 | description" convention into its ticket ids
/// ("BLI-1873, BLI-1845") and the description, dropping the "[staging]" tag.
package func splitTitle(_ title: String) -> (tickets: String?, description: String) {
    let pattern = #"^(?:\[[^\]]+\]\s*)?((?:[A-Z]+-\d+[,\s]*)*)\|\s*"#
    guard let match = try? NSRegularExpression(pattern: pattern)
            .firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
          let ids = Range(match.range(at: 1), in: title),
          let whole = Range(match.range, in: title) else { return (nil, title) }
    let tickets = title[ids].trimmingCharacters(in: CharacterSet(charactersIn: ", "))
    return (tickets.isEmpty ? nil : tickets, String(title[whole.upperBound...]))
}

/// "[staging] BLI-1637 | Fix it" → "BLI-1637 Fix it".
func cleanTitle(_ title: String) -> String {
    let (tickets, description) = splitTitle(title)
    return [tickets, description].compactMap { $0 }.joined(separator: " ")
}

package func relativeTime(_ date: Date?) -> String {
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
package func shortDate(_ date: Date?) -> String {
    guard let date else { return "" }
    let thisYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
    return date.formatted(thisYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
}

package let isoFormatter: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()

/// GitHub's dates have no fractional seconds ("2026-10-21T10:24:41Z"), which `isoFormatter` rejects.
let wholeSecondsISOFormatter = ISO8601DateFormatter()

package func parseISO(_ s: String?) -> Date? {
    guard let s else { return nil }
    if let d = isoFormatter.date(from: s) ?? wholeSecondsISOFormatter.date(from: s) { return d }
    // ISO8601DateFormatter rejects microsecond precision.
    let trimmed = s.replacingOccurrences(of: #"(\.\d{3})\d+"#, with: "$1", options: .regularExpression)
    return isoFormatter.date(from: trimmed)
}

/// How long to wait before polling a source again: its usual interval while it works, and after
/// failures a delay that starts at `retry` and doubles up to `maxDelay`.
package struct Backoff {
    let interval: TimeInterval
    let retry: TimeInterval
    let maxDelay: TimeInterval
    private(set) var failures = 0

    package init(interval: TimeInterval, retry: TimeInterval, maxDelay: TimeInterval) {
        self.interval = interval
        self.retry = retry
        self.maxDelay = maxDelay
    }

    package var delay: TimeInterval {
        guard failures > 0 else { return interval }
        return min(maxDelay, retry * pow(2, Double(min(failures - 1, 16))))
    }

    package mutating func succeeded() { failures = 0 }
    package mutating func failed() { failures += 1 }
}
