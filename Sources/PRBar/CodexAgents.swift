import Foundation
import SQLite3

/// Reads Codex (CLI and desktop app) threads from ~/.codex/state_*.sqlite and works out each
/// thread's state from the task events at the end of its rollout log.
final class CodexAgents {
    private let codexDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".codex")

    /// Without a running Codex process, only threads with an unfinished task are shown.
    private let recentWindow: TimeInterval = 12 * 3600
    /// A task with no new events for this long is treated as abandoned rather than working.
    private let staleTask: TimeInterval = 15 * 60

    private struct Thread {
        let id, rolloutPath, cwd, title: String
        let branch: String?
        let updated: Date
    }

    func poll() -> [Agent] {
        guard let db = openDatabase() else { return [] }
        defer { sqlite3_close(db) }

        let running = isCodexRunning()
        let since = Date().addingTimeInterval(-(running ? recentWindow : staleTask))
        return threads(db, updatedSince: since).compactMap { t in
            let (state, detail) = taskState(t)
            if !running && state == .idle { return nil }
            return Agent(
                id: t.id,
                kind: .codex,
                source: "Codex",
                name: t.title,
                state: state,
                detail: detail,
                lastActivity: t.updated,
                prRepo: nil,
                prNumber: nil,
                branches: t.branch.map { [$0] } ?? [],
                ticket: ticketID(in: (t.cwd as NSString).lastPathComponent) ?? t.branch.flatMap(ticketID(in:)),
                // Opens the thread in the Codex app (part of ChatGPT.app).
                openURL: URL(string: "codex://threads/\(t.id)"),
                resumeCommand: "cd \(shellQuote(t.cwd)) && codex resume \(t.id)",
                cwd: t.cwd,
                worktree: worktreeName(containing: t.cwd)
            )
        }
    }

    /// Threads from the last two weeks, for opening the latest chat on a PR. State isn't read here.
    func history() -> [Agent] {
        guard let db = openDatabase() else { return [] }
        defer { sqlite3_close(db) }
        return threads(db, updatedSince: Date().addingTimeInterval(-14 * 86400), limit: 200).map { t in
            Agent(
                id: t.id, kind: .codex, source: "Codex", name: t.title, state: .idle, detail: nil,
                lastActivity: t.updated, prRepo: nil, prNumber: nil,
                // Not the branch: it's whatever the checkout had then, not necessarily what the thread worked on.
                branches: [],
                ticket: ticketID(in: (t.cwd as NSString).lastPathComponent) ?? ticketID(in: t.title),
                openURL: URL(string: "codex://threads/\(t.id)"),
                resumeCommand: nil, running: false, cwd: t.cwd, worktree: worktreeName(containing: t.cwd)
            )
        }
    }

    // MARK: State database

    private func openDatabase() -> OpaquePointer? {
        // The schema version is in the file name (state_5.sqlite); use the newest.
        let files = (try? FileManager.default.contentsOfDirectory(atPath: codexDir.path)) ?? []
        let newest = files
            .filter { $0.hasPrefix("state_") && $0.hasSuffix(".sqlite") }
            .max { (Int($0.dropFirst(6).dropLast(7)) ?? 0) < (Int($1.dropFirst(6).dropLast(7)) ?? 0) }
        guard let newest else { return nil }

        var db: OpaquePointer?
        let path = codexDir.appendingPathComponent(newest).path
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        sqlite3_busy_timeout(db, 500)
        return db
    }

    private func threads(_ db: OpaquePointer, updatedSince since: Date, limit: Int = 25) -> [Thread] {
        let sql = """
            SELECT id, rollout_path, cwd, COALESCE(NULLIF(name, ''), title), git_branch, updated_at_ms
            FROM threads
            WHERE archived = 0 AND updated_at_ms >= ?
              -- Threads you started; Claude Code sessions Codex imports have no thread_source.
              AND thread_source = 'user'
              -- Internal sub-agents (e.g. guardian reviews) belong to their parent thread.
              AND source NOT LIKE '{%'
            ORDER BY updated_at_ms DESC
            LIMIT \(limit)
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, Int64(since.timeIntervalSince1970 * 1000))

        func text(_ i: Int32) -> String? {
            sqlite3_column_text(stmt, i).map { String(cString: $0) }
        }
        let imported = importedThreadIDs()
        var result: [Thread] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = text(0), let rollout = text(1), !imported.contains(id) else { continue }
            result.append(Thread(
                id: id,
                rolloutPath: rollout,
                cwd: text(2) ?? "",
                title: oneLine(text(3) ?? id),
                branch: text(4).flatMap { $0.isEmpty ? nil : $0 },
                updated: Date(timeIntervalSince1970: Double(sqlite3_column_int64(stmt, 5)) / 1000)
            ))
        }
        return result
    }

    private var importsCache: (modified: Date, ids: Set<String>)?

    /// Claude Code sessions Codex Desktop imported as threads; they're already listed as Claude agents.
    private func importedThreadIDs() -> Set<String> {
        let url = codexDir.appendingPathComponent("external_agent_session_imports.json")
        guard let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return [] }
        if let c = importsCache, c.modified == modified { return c.ids }
        let records = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any])?["records"] as? [[String: Any]] ?? []
        let ids = Set(records.compactMap { $0["imported_thread_id"] as? String })
        importsCache = (modified, ids)
        return ids
    }

    // MARK: Rollout log

    /// Working if the last task started hasn't completed, needs you if it stopped on an approval request.
    private func taskState(_ t: Thread) -> (AgentState, String?) {
        let url = URL(fileURLWithPath: t.rolloutPath)
        guard let handle = try? FileHandle(forReadingFrom: url) else { return (.idle, nil) }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let tailStart = size > 256_000 ? size - 256_000 : 0
        try? handle.seek(toOffset: tailStart)
        let tail = (try? handle.readToEnd()) ?? Data()

        // The tail's first line is cut off unless the tail is the whole file.
        let lines = tail.split(separator: newline, omittingEmptySubsequences: false)
        let events = lines.dropFirst(tailStart > 0 ? 1 : 0).compactMap(Self.event)

        // A task that has logged more than the tail since it started (long tool output) has its
        // task_started before the tail, so the state at the tail's start comes from the file before it.
        var inTask = false
        if tailStart > 0, !events.contains(where: { Self.boundaries.contains($0.type) }) {
            inTask = taskOpen(handle, path: t.rolloutPath, before: tailStart, lineRest: lines.first.map { Data($0) } ?? Data())
        }

        var awaitingApproval = false
        var lastPrompt: String?
        for (type, payload) in events {
            switch type {
            case "task_started": inTask = true; awaitingApproval = false
            case "task_complete", "turn_aborted": inTask = false; awaitingApproval = false
            case "user_message": lastPrompt = (payload["message"] as? String).map { "› " + oneLine($0) }
            case let x where x.hasSuffix("approval_request"): awaitingApproval = true
            default: if inTask { awaitingApproval = false }
            }
        }

        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? t.updated
        if inTask && -modified.timeIntervalSinceNow < staleTask {
            return (awaitingApproval ? .needsYou : .working, lastPrompt)
        }
        return (.idle, lastPrompt)
    }

    private let newline = UInt8(ascii: "\n")
    private static let boundaries: Set<String> = ["task_started", "task_complete", "turn_aborted"]

    /// An event_msg line's payload type and payload.
    private static func event(_ line: Data.SubSequence) -> (type: String, payload: [String: Any])? {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
              obj["type"] as? String == "event_msg",
              let payload = obj["payload"] as? [String: Any],
              let type = payload["type"] as? String else { return nil }
        return (type, payload)
    }

    /// Per rollout file: the offset scanned up to and whether a task was open there. The log is only
    /// appended to, so a later scan only reads back to that offset instead of to the file's start.
    private var openTaskCache: [String: (offset: UInt64, open: Bool)] = [:]

    /// Whether the last task boundary before `offset` is a task_started, read backwards in chunks.
    /// `lineRest` is the part of the line `offset` falls in that lies after it, which counts as before.
    private func taskOpen(_ handle: FileHandle, path: String, before offset: UInt64, lineRest: Data) -> Bool {
        // The cached scan covered everything before its offset, including the line that offset falls in.
        var floor: UInt64 = 0
        var fallback = false
        if let cached = openTaskCache[path], cached.offset <= offset {
            floor = cached.offset
            fallback = cached.open
        }
        let chunkSize: UInt64 = 1 << 20
        var end = offset
        var carry = lineRest
        var found: Bool?
        while found == nil && end > floor {
            let start = max(floor, end > chunkSize ? end - chunkSize : 0)
            try? handle.seek(toOffset: start)
            let chunk = ((try? handle.read(upToCount: Int(end - start))) ?? Data()) + carry
            var lines = chunk.split(separator: newline, omittingEmptySubsequences: false)
            // The first line began before `start`: it's finished by the next chunk, or, at the
            // floor, it's the line the cached scan already counted.
            if start > 0 { carry = Data(lines.removeFirst()) }
            found = Self.lastBoundary(in: lines)
            end = start
        }
        let open = found ?? fallback
        openTaskCache[path] = (offset, open)
        return open
    }

    /// True for task_started, false for task_complete or turn_aborted, nil if the lines hold neither.
    private static func lastBoundary(in lines: [Data.SubSequence]) -> Bool? {
        let markers = boundaries.map { Data($0.utf8) }
        for line in lines.reversed() where markers.contains(where: { line.range(of: $0) != nil }) {
            if let (type, _) = event(line), boundaries.contains(type) { return type == "task_started" }
        }
        return nil
    }

    private var codexRunning: (running: Bool, at: Date)?

    /// Asked at most every 15 seconds: it starts a process, and polls come every 2.
    private func isCodexRunning() -> Bool {
        if let c = codexRunning, -c.at.timeIntervalSinceNow < 15 { return c.running }
        let running = (try? Shell.run(["pgrep", "-i", "codex"], timeout: 5)) != nil
        codexRunning = (running, Date())
        return running
    }
}
