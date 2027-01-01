import Foundation

/// Indexes recent Claude Code transcripts (including sessions that have ended) so a PR can
/// open the latest chat that worked on it. Only what was appended since the last poll is read.
final class SessionHistory {
    private let projects: URL
    private let window: TimeInterval = 14 * 86400

    /// What a transcript has said so far.
    struct Summary {
        var reader: LineReader
        var modified: Date?
        var prNumber: Int?
        var prRepo: String?
        /// Every PR the session opened or worked on, as lowercase "owner/name#number".
        var openedPRs: Set<String> = []
        var title: String?
        var cwd: String?
        var entrypoint: String?
        /// Built when the file changes, since finding its worktree walks the disk.
        var agent: Agent?

        init(url: URL) {
            reader = LineReader(url: url)
        }
    }

    private var cache: [String: Summary] = [:]

    /// Every PR the sessions read by the last poll opened or worked on, as lowercase "owner/name#number".
    var openedPRs: Set<String> { cache.values.reduce(into: []) { $0.formUnion($1.openedPRs) } }

    init(projects: URL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/projects")) {
        self.projects = projects
    }

    func poll() -> [Agent] {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-window)
        var seen = Set<String>()
        var agents: [Agent] = []

        let dirs = (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
        for dir in dirs {
            let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for file in files where file.pathExtension == "jsonl" {
                guard let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                      modified > cutoff else { continue }
                seen.insert(file.path)
                var summary = cache[file.path] ?? Summary(url: file)
                if summary.modified != modified {
                    Self.update(&summary)
                    summary.modified = modified
                    summary.agent = Self.agent(from: summary, modified: modified)
                    cache[file.path] = summary
                }
                if let agent = summary.agent { agents.append(agent) }
            }
        }
        cache = cache.filter { seen.contains($0.key) }
        return agents
    }

    private static let markers = ["\"type\":\"pr-link\"", "\"type\":\"ai-title\"", "\"type\":\"custom-title\""]
        .map { Data($0.utf8) }
    private static let cwdMarker = Data("\"cwd\":\"".utf8)

    /// Reads the lines appended since the last update. Only lines carrying a marker are JSON-decoded,
    /// and of the rest only the newest that has a cwd.
    static func update(_ summary: inout Summary) {
        // Without a pool per piece, macOS keeps every piece of every transcript until the whole poll
        // ends, which on the first poll is gigabytes.
        while autoreleasepool(invoking: { readPiece(&summary) }) {}
    }

    /// Reads the next piece of the transcript; false when there is nothing more to read.
    private static func readPiece(_ summary: inout Summary) -> Bool {
        guard let read = summary.reader.read() else { return false }
        if read.restarted {
            summary = Summary(url: summary.reader.url)
            return true
        }
        for line in read.lines where markers.contains(where: { line.range(of: $0) != nil }) {
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            switch obj["type"] as? String {
            case "pr-link":
                summary.prNumber = obj["prNumber"] as? Int
                summary.prRepo = obj["prRepository"] as? String
                if let repo = summary.prRepo, let number = summary.prNumber {
                    summary.openedPRs.insert("\(repo)#\(number)".lowercased())
                }
            case "ai-title": summary.title = obj["aiTitle"] as? String ?? summary.title
            case "custom-title": summary.title = obj["customTitle"] as? String ?? summary.title
            default: break
            }
        }
        for line in read.lines.reversed() where line.range(of: cwdMarker) != nil {
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let cwd = obj["cwd"] as? String else { continue }
            summary.cwd = cwd
            summary.entrypoint = obj["entrypoint"] as? String
            break
        }
        return read.more
    }

    static func agent(from summary: Summary, modified: Date) -> Agent? {
        // Sessions that never did anything (no title, no PR) aren't worth offering.
        guard let cwd = summary.cwd, summary.title != nil || summary.prNumber != nil else { return nil }
        let title = summary.title
        let sessionId = summary.reader.url.deletingPathExtension().lastPathComponent
        return Agent(
            id: sessionId,
            kind: .local,
            source: claudeSource(for: summary.entrypoint),
            name: title.map(oneLine) ?? sessionId,
            state: .idle,
            detail: nil,
            lastActivity: modified,
            prRepo: summary.prRepo,
            prNumber: summary.prNumber,
            // Not the branch: in a shared checkout it's whatever was checked out, not what the session worked on.
            branches: [],
            ticket: ticketID(in: folderName(cwd)) ?? title.flatMap(ticketID(in:)),
            openURL: nil,
            resumeCommand: "cd \(shellQuote(cwd)) && claude --resume \(sessionId)",
            running: false,
            cwd: cwd,
            worktree: worktreeName(containing: cwd)
        )
    }
}
