import Foundation
import PRBarCore
import SQLite3

/// What the agents in T3 Code are working on: their recent screenshots, last words and open questions.
/// T3's database holds gigabytes, so every query goes through a thread's own index, and after the first
/// look only what changed is read. Not thread-safe; use it from one queue.
final class T3Work {
    /// An image an agent took or looked at.
    struct Shot: Equatable, Identifiable {
        let path: String
        let at: Date?

        /// Agents often save over the same file, so the time tells one screenshot from the next.
        var id: String { "\(path)@\(at?.timeIntervalSince1970 ?? 0)" }
    }

    struct Summary: Equatable {
        /// Newest first.
        var shots: [Shot] = []
        var latest: String? = nil
        var questions: [QuestionSet] = []
        /// It wants permission for something, which only you can give, in T3 Code.
        var needsPermission = false
        /// What it or its subagents have open with you, by request id.
        var requests: [String] = []

        var isEmpty: Bool { self == Summary() }
    }

    private struct Seen {
        var shots: [String: (order: Int, at: Date?)] = [:]
        var updatedAt = ""
    }

    static let shotLimit = 12
    /// How many of a thread's newest items the first look goes through.
    private static let firstLook = 300

    private let database: URL
    private var seen: [String: Seen] = [:]

    init(stateDirectory: URL = T3Agents.defaultStateDirectory) {
        database = stateDirectory.appendingPathComponent("statev2.sqlite")
    }

    func summaries(_ threadIDs: [String]) throws -> [String: Summary] {
        let db = try Database(database)
        seen = seen.filter { threadIDs.contains($0.key) }
        let open = try openRequests(db)
        var summaries: [String: Summary] = [:]
        for id in threadIDs {
            var summary = Summary()
            summary.shots = try shots(id, db)
            summary.latest = try lastMessage(in: id, db)
            summary.requests = open.filter { $0.thread == id }.map(\.id)
            summary.needsPermission = open.contains { $0.thread == id && $0.kind != "user_input" }
            summary.questions = try open.filter { $0.thread == id && $0.kind == "user_input" }.compactMap { try questions(request: $0.id, agent: id, db) }
            summaries[id] = summary
        }
        return summaries
    }

    func title(of threadID: String) throws -> String? {
        try Database(database).rows("SELECT title FROM orchestration_v2_projection_threads WHERE thread_id = ?", [threadID]) {
            $0.text(0)
        }.first ?? nil
    }

    /// The thread you see for this one: itself, or for a subagent's the one that started it.
    func owner(of threadID: String) throws -> (thread: String, title: String)? {
        try Database(database).rows("""
            WITH RECURSIVE up(id, title, relation, parent, depth) AS (
                SELECT thread_id, title, json_extract(payload_json, '$.lineage.relationshipToParent'), json_extract(payload_json, '$.lineage.parentThreadId'), 0
                FROM orchestration_v2_projection_threads WHERE thread_id = ?
                UNION ALL
                SELECT thread.thread_id, thread.title, json_extract(thread.payload_json, '$.lineage.relationshipToParent'),
                       json_extract(thread.payload_json, '$.lineage.parentThreadId'), up.depth + 1
                FROM up JOIN orchestration_v2_projection_threads thread ON thread.thread_id = up.parent
                WHERE up.relation = 'subagent' AND up.depth < 20
            )
            SELECT id, title FROM up ORDER BY depth DESC LIMIT 1
            """, [threadID]) { ($0.text(0) ?? "", $0.text(1) ?? "") }.first
    }

    /// A pull request a thread opened or took over.
    struct ThreadPR: Equatable {
        /// "owner/repo#number", in lowercase.
        let key: String
        let url: URL?
        let state: String?
        let isDraft: Bool
        /// "passing", "failing" or "pending".
        let checks: String?
        let base: String?
        let mergedAt: Date?
        /// When it was closed, merged or not.
        var closedAt: Date? = nil

        var number: Int { key.split(separator: "#").last.flatMap { Int($0) } ?? 0 }
        var isOpen: Bool { state == "open" || state == nil }
    }

    /// The pull requests of these threads, also of ones that aren't open any more.
    func pullRequests(of threadIDs: Set<String>) throws -> [String: [ThreadPR]] {
        struct Link: Decodable {
            struct Snapshot: Decodable {
                let state, checksState, baseBranch, mergedAt, closedAt: String?
                let isDraft: Bool?
            }
            let repository: String?
            let number: Int?
            let url: URL?
            let source: String?
            let snapshot: Snapshot?
        }
        let db = try Database(database)
        var found: [String: [ThreadPR]] = [:]
        for id in threadIDs {
            let json = try db.rows("SELECT json_extract(payload_json, '$.pullRequests') FROM orchestration_v2_projection_threads WHERE thread_id = ?", [id]) { $0.text(0) }.first ?? nil
            let links = json.flatMap { try? JSONDecoder().decode([Link].self, from: Data($0.utf8)) } ?? []
            found[id] = links.compactMap { link in
                // It links others too, such as the ones below its own in a stack.
                guard let repo = link.repository, let number = link.number, link.source == "created" || link.source == "agent" else { return nil }
                let now = link.snapshot
                return ThreadPR(key: "\(repo.lowercased())#\(number)", url: link.url, state: now?.state, isDraft: now?.isDraft == true,
                                checks: now?.checksState, base: now?.baseBranch, mergedAt: parseISO(now?.mergedAt), closedAt: parseISO(now?.closedAt))
            }
        }
        return found
    }

    /// When a thread was settled, archived or deleted, or nil while it's open.
    func closedAt(_ threadID: String) throws -> Date? {
        try Database(database).rows("""
            SELECT COALESCE(deleted_at, archived_at, json_extract(payload_json, '$.settledAt')) FROM orchestration_v2_projection_threads WHERE thread_id = ?
            """, [threadID]) { parseISO($0.text(0)) }.first ?? nil
    }

    /// The last thing the agent wrote.
    func lastMessage(in threadID: String) throws -> String? { try lastMessage(in: threadID, Database(database)) }

    private func lastMessage(in threadID: String, _ db: Database) throws -> String? {
        try db.rows("""
            SELECT json_extract(payload_json, '$.text') FROM orchestration_v2_projection_turn_items
            WHERE thread_id = ? AND type = 'assistant_message' ORDER BY ordinal DESC LIMIT 1
            """, [threadID]) { $0.text(0) }.first ?? nil
    }

    /// The thread you looked at last in T3 Code.
    func lastViewed() throws -> OpenChat? {
        try Database(database).rows("""
            SELECT thread.thread_id, thread.title, project.title, json_extract(thread.payload_json, '$.lastVisitedAt') AS visited
            FROM orchestration_v2_projection_threads thread
            JOIN projection_projects project ON project.project_id = thread.project_id
            WHERE thread.deleted_at IS NULL AND thread.archived_at IS NULL AND visited IS NOT NULL
              AND json_extract(thread.payload_json, '$.lineage.relationshipToParent') IS NOT 'subagent'
            ORDER BY visited DESC LIMIT 1
            """, []) { row in
            OpenChat(place: .t3, agent: "t3:\(row.text(0) ?? "")", title: row.text(1) ?? "", project: row.text(2), viewedAt: parseISO(row.text(3)))
        }.first
    }

    // MARK: Requests

    /// Every open request, once for its own thread and once for each thread above a subagent's.
    private func openRequests(_ db: Database) throws -> [(id: String, kind: String, thread: String)] {
        try db.rows("""
            WITH RECURSIVE open(id, kind, thread_id) AS (
                SELECT runtime_request_id, kind, thread_id FROM orchestration_v2_projection_runtime_requests
                WHERE status = 'pending' AND kind <> 'auth_refresh'
                UNION
                SELECT open.id, open.kind, json_extract(thread.payload_json, '$.lineage.parentThreadId')
                FROM open JOIN orchestration_v2_projection_threads thread ON thread.thread_id = open.thread_id
                WHERE json_extract(thread.payload_json, '$.lineage.relationshipToParent') = 'subagent'
            )
            SELECT id, kind, thread_id FROM open WHERE thread_id IS NOT NULL
            """, []) { ($0.text(0) ?? "", $0.text(1) ?? "", $0.text(2) ?? "") }
    }

    /// How what the CEO wrote about was dealt with, or nil while it still needs you.
    func outcome(of watched: CEONews.Watched) throws -> CEONews.Outcome? {
        let db = try Database(database)
        let since = isoFormatter.string(from: watched.since)
        // The requests it had open then. Messages from before 0.1.56 only have the time.
        let requests = try (watched.requests.isEmpty
            ? db.rows("""
                SELECT kind, status, json_extract(payload_json, '$.decision') FROM orchestration_v2_projection_runtime_requests
                WHERE thread_id = ?1 AND kind <> 'auth_refresh' AND created_at <= ?2 AND (resolved_at IS NULL OR resolved_at > ?2)
                """, [watched.threadID, since]) { [$0.text(0), $0.text(1), $0.text(2)] }
            : watched.requests.flatMap { id in
                try db.rows("""
                    SELECT kind, status, json_extract(payload_json, '$.decision') FROM orchestration_v2_projection_runtime_requests
                    WHERE runtime_request_id = ?
                    """, [id]) { [$0.text(0), $0.text(1), $0.text(2)] }
            })
        if requests.contains(where: { $0[1] == "pending" }) { return nil }
        let outcomes = Set(requests.map { Self.outcome(kind: $0[0], status: $0[1], decision: $0[2]) })
        if let outcome = outcomes.first { return outcomes.count == 1 ? outcome : .handled }

        // It had finished: a new turn, or putting the thread away, means you or someone else went on with it.
        let wentOn = try !db.rows("""
            SELECT 1 FROM orchestration_v2_projection_runs WHERE thread_id = ? AND requested_at > ? LIMIT 1
            """, [watched.threadID, since]) { _ in true }.isEmpty
        return try wentOn || !isOpen(watched.threadID, db) ? .handled : nil
    }

    /// Whether a thread is still open: not settled, archived or deleted.
    func isOpen(_ threadID: String) throws -> Bool { try isOpen(threadID, Database(database)) }

    private func isOpen(_ threadID: String, _ db: Database) throws -> Bool {
        try !db.rows("""
            SELECT 1 FROM orchestration_v2_projection_threads
            WHERE thread_id = ? AND deleted_at IS NULL AND archived_at IS NULL AND json_extract(payload_json, '$.settledAt') IS NULL
            """, [threadID]) { _ in true }.isEmpty
    }

    private static func outcome(kind: String?, status: String?, decision: String?) -> CEONews.Outcome {
        guard status == "resolved" else { return .handled }
        if kind == "user_input" { return .answered }
        switch decision {
        case "accept", "acceptForSession", "acceptAlways": return .approved
        case "decline": return .denied
        default: return .handled
        }
    }

    // MARK: Screenshots

    private func shots(_ threadID: String, _ db: Database) throws -> [Shot] {
        var known = seen[threadID] ?? Seen()
        // `>=`, since two items can share a timestamp; paths already known are only updated.
        let items = try db.rows("""
            SELECT ordinal, updated_at, payload_json FROM orchestration_v2_projection_turn_items
            WHERE thread_id = ?1 AND type IN ('dynamic_tool', 'assistant_message') AND updated_at >= ?2
              AND ordinal > COALESCE((SELECT ordinal FROM orchestration_v2_projection_turn_items
                                      WHERE thread_id = ?1 ORDER BY ordinal DESC LIMIT 1 OFFSET \(Self.firstLook)), -1)
            """, [threadID, known.updatedAt]) { row in
            (order: row.int(0), at: row.text(1) ?? "", payload: row.text(2) ?? "")
        }
        for item in items {
            known.updatedAt = max(known.updatedAt, item.at)
            for path in Self.imagePaths(in: item.payload) where (known.shots[path]?.order ?? -1) <= item.order {
                known.shots[path] = (item.order, parseISO(item.at))
            }
        }
        seen[threadID] = known
        return known.shots.sorted { $0.value.order > $1.value.order }.lazy
            .filter { FileManager.default.fileExists(atPath: $0.key) }
            .prefix(Self.shotLimit)
            .map { Shot(path: $0.key, at: $0.value.at) }
    }

    /// The image files a stored item names, in order, leaving out the pictures you sent the agent. Items can
    /// hold whole images as text, so this looks for file endings and only reads what's in front of them.
    static func imagePaths(in payload: String) -> [String] {
        var payload = payload
        return payload.withUTF8 { text in
            guard let base = text.baseAddress else { return [] }
            var ends: [Int] = []
            for ending in [".png", ".jpg", ".jpeg", ".webp"] {
                var from = 0
                while let hit = memmem(base + from, text.count - from, ending, ending.utf8.count) {
                    from = UnsafeRawPointer(base).distance(to: UnsafeRawPointer(hit)) + ending.utf8.count
                    ends.append(from)
                }
            }
            return ends.sorted().compactMap { end in
                // One more character, to see that the ending really ends the name.
                let around = String(decoding: text[max(0, end - 420)..<min(end + 1, text.count)], as: UTF8.self)
                let matches = imagePath.matches(in: around, range: NSRange(around.startIndex..., in: around))
                guard let last = matches.last, let range = Range(last.range, in: around),
                      around[range.upperBound...].unicodeScalars.count <= (end < text.count ? 1 : 0) else { return nil }
                return around[range].contains("/userdata/attachments/") ? nil : String(around[range])
            }
        }
    }

    private static let imagePath = try! NSRegularExpression(
        pattern: #"(?<![\w.~/-])/(?:Users|private|tmp|var|Volumes)/[^"\\\n:*?<>|`()]{1,400}?\.(?:png|jpe?g|webp)(?!\w)"#)

    // MARK: Questions

    /// What a request asks, or nil when it isn't there.
    private func questions(request: String, agent: String, _ db: Database) throws -> QuestionSet? {
        struct Stored: Decodable {
            struct Option: Decodable {
                let label: String
                let description: String?
            }
            let id: String?
            let question: String
            let options: [Option]?
            let multiSelect: Bool?
        }
        let rows = try db.rows("""
            SELECT request.thread_id, json_extract(item.payload_json, '$.questions'),
                   (SELECT title FROM orchestration_v2_projection_threads thread WHERE thread.thread_id = ?2)
            FROM orchestration_v2_projection_runtime_requests request
            JOIN orchestration_v2_projection_turn_items item ON item.node_id = request.node_id AND item.type = 'user_input_request'
            WHERE request.runtime_request_id = ?1
            """, [request, agent]) { ($0.text(0), $0.text(1), $0.text(2)) }
        guard let row = rows.first, let json = row.1, let stored = try? JSONDecoder().decode([Stored].self, from: Data(json.utf8)), !stored.isEmpty else { return nil }
        return QuestionSet(id: request, threadID: row.0 ?? agent, title: row.2 ?? "", questions: stored.map { question in
            .init(id: question.id ?? question.question, text: question.question,
                  options: (question.options ?? []).map { .init(label: $0.label, description: $0.description) },
                  allowsSeveral: question.multiSelect ?? false)
        }, isRequest: true)
    }

    /// How a request was closed: nil while it's open, and no answers when it was cancelled.
    func answers(to request: String) throws -> [String: QuestionAnswer]? {
        let rows = try Database(database).rows("""
            SELECT status, json_extract(payload_json, '$.answers') FROM orchestration_v2_projection_runtime_requests WHERE runtime_request_id = ?
            """, [request]) { ($0.text(0), $0.text(1)) }
        guard let row = rows.first, row.0 != "pending" else { return nil }
        return Self.answers(in: row.1)
    }

    private static func answers(in json: String?) -> [String: QuestionAnswer] {
        let stored = json.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
        return stored.mapValues { value in
            if let several = value as? [String] { return QuestionAnswer(picked: several) }
            return QuestionAnswer(text: value as? String ?? "")
        }
    }

    // MARK: What you did in T3 Code

    /// When you last wrote in a thread yourself. What agents and the CEO send is marked as theirs.
    func lastWroteYourself(in threadID: String) throws -> Date? {
        try Database(database).rows("""
            SELECT created_at FROM orchestration_v2_projection_messages
            WHERE thread_id = ? AND role = 'user' AND json_extract(payload_json, '$.createdBy') = 'user'
              AND COALESCE(json_extract(payload_json, '$.creationSource'), '') NOT IN ('mcp', 'provider', 'server')
            ORDER BY created_at DESC LIMIT 1
            """, [threadID]) { parseISO($0.text(0)) }.first ?? nil
    }

    /// Questions agents asked that were answered, and when.
    struct Answered {
        let set: QuestionSet
        let answers: [String: QuestionAnswer]
        let at: Date
        /// An agent that was working then may have answered it, with T3 Code's tools. T3 Code doesn't keep who did.
        let maybeByAgent: Bool
    }

    /// The questions answered after `start` and up to `end`, leaving out the requests `known` has.
    func answered(from start: Date, to end: Date, except known: (String) -> Bool) throws -> [Answered] {
        let db = try Database(database)
        let rows = try db.rows("""
            SELECT runtime_request_id, thread_id, created_at, resolved_at, json_extract(payload_json, '$.answers')
            FROM orchestration_v2_projection_runtime_requests
            WHERE kind = 'user_input' AND status = 'resolved' AND resolved_at > ? AND resolved_at <= ? ORDER BY resolved_at
            """, [isoFormatter.string(from: start), isoFormatter.string(from: end)]) { row in
            (id: row.text(0) ?? "", thread: row.text(1) ?? "", asked: row.text(2) ?? "", at: row.text(3) ?? "", answers: row.text(4))
        }
        return try rows.filter { !known($0.id) }.compactMap { row in
            let answers = Self.answers(in: row.answers)
            guard !answers.isEmpty, let at = parseISO(row.at), let set = try questions(request: row.id, agent: row.thread, db) else { return nil }
            return Answered(set: set, answers: answers, at: at, maybeByAgent: try mayHaveAnswered(row.id, asked: row.asked, at: row.at, db))
        }
    }

    /// Looks through what the agents that were working then did, for a call that names the request and responds to it.
    private func mayHaveAnswered(_ request: String, asked: String, at: String, _ db: Database) throws -> Bool {
        let runs = try db.rows("""
            SELECT run_id FROM orchestration_v2_projection_runs WHERE requested_at <= ?1 AND (completed_at IS NULL OR completed_at >= ?1)
            """, [at]) { $0.text(0) ?? "" }
        return try runs.contains { run in
            try !db.rows("""
                SELECT 1 FROM orchestration_v2_projection_turn_items
                WHERE run_id = ?1 AND type IN ('dynamic_tool', 'command_execution') AND updated_at >= ?2
                  AND instr(payload_json, 't3_pending_request') > 0 AND instr(payload_json, 'respond"') > 0 AND instr(payload_json, ?3) > 0
                LIMIT 1
                """, [run, asked, request]) { _ in true }.isEmpty
        }
    }
}

/// T3's state database, opened read-only for a few queries.
private final class Database {
    struct Row {
        let statement: OpaquePointer?

        func text(_ column: Int32) -> String? {
            sqlite3_column_text(statement, column).map { String(cString: $0) }
        }

        func int(_ column: Int32) -> Int { Int(sqlite3_column_int64(statement, column)) }
    }

    private var db: OpaquePointer?

    init(_ file: URL) throws {
        let status = sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil)
        guard status == SQLITE_OK else {
            sqlite3_close(db)
            db = nil
            throw Shell.Failure(description: "Couldn't read T3 Code's threads")
        }
        sqlite3_busy_timeout(db, 250)
    }

    deinit { sqlite3_close(db) }

    func rows<Value>(_ sql: String, _ bindings: [String], _ read: (Row) -> Value) throws -> [Value] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw failure() }
        // SQLITE_TRANSIENT: SQLite copies the string before the call returns.
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, value) in bindings.enumerated() {
            sqlite3_bind_text(statement, Int32(i + 1), value, -1, copy)
        }

        var values: [Value] = []
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            values.append(read(Row(statement: statement)))
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw failure() }
        return values
    }

    private func failure() -> Shell.Failure {
        Shell.Failure(description: "Couldn't read T3 Code's threads: \(String(cString: sqlite3_errmsg(db)))")
    }
}
