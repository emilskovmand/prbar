import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif

package final class T3Agents {
    struct Chat {
        let agent: Agent
        let listed: Bool
        let nativeSessionIDs: Set<String>
    }

    /// The chats to list, and the T3 thread link of every Claude Code or Codex session T3 runs.
    /// Those sessions also show up as plain local agents (T3's delegated subagent threads aren't
    /// listed as chats at all), and only T3 can open them at their thread.
    struct Snapshot {
        var chats: [Chat] = []
        var threadURLs: [String: URL] = [:]
    }

    private let stateDirectory: URL

    package static let defaultStateDirectory: URL = {
        let home =
            ProcessInfo.processInfo.environment["T3CODE_HOME"].flatMap { $0.isEmpty ? nil : $0 }
            ?? NSHomeDirectory() + "/.t3"
        return URL(fileURLWithPath: home).appendingPathComponent("userdata")
    }()

    init(stateDirectory: URL = T3Agents.defaultStateDirectory) {
        self.stateDirectory = stateDirectory
    }

    func poll() -> Snapshot {
        let environmentFile = stateDirectory.appendingPathComponent("environment-id")
        guard
            let environmentID = try? String(contentsOf: environmentFile, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines), !environmentID.isEmpty
        else { return Snapshot() }

        var db: OpaquePointer?
        let path = stateDirectory.appendingPathComponent("statev2.sqlite").path
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return Snapshot() }
        sqlite3_busy_timeout(db, 250)
        return Snapshot(chats: chats(db, environmentID: environmentID),
                        threadURLs: threadURLs(db, environmentID: environmentID))
    }

    private func chats(_ db: OpaquePointer?, environmentID: String) -> [Chat] {

        // strftime, because Ubuntu 22.04's SQLite (3.37) is older than unixepoch().
        let sql = """
            SELECT thread.thread_id, thread.title, thread.updated_at, project.workspace_root,
                   json_extract(thread.payload_json, '$.worktreePath'),
                   json_extract(thread.payload_json, '$.branch'),
                   (json_extract(thread.payload_json, '$.settledAt') IS NULL
                    AND json_extract(thread.payload_json, '$.settledOverride') IS NOT 'settled'),
                   json_extract(thread.payload_json, '$.linkedPullRequest'),
                   json_extract(thread.payload_json, '$.pullRequests'),
                   json_extract(thread.payload_json, '$.branchPullRequest'),
                   EXISTS (SELECT 1 FROM orchestration_v2_projection_runtime_requests request
                           WHERE request.thread_id = thread.thread_id AND request.status = 'pending'
                             AND request.kind <> 'auth_refresh'),
                   (SELECT run.status FROM orchestration_v2_projection_runs run
                    WHERE run.thread_id = thread.thread_id
                    ORDER BY run.status IN ('preparing', 'starting', 'running') DESC, run.status = 'waiting' DESC,
                             run.status = 'queued' DESC, run.ordinal DESC LIMIT 1),
                   (SELECT json_group_array(DISTINCT json_extract(provider.payload_json, '$.nativeThreadRef.nativeId'))
                    FROM orchestration_v2_projection_provider_threads provider
                    WHERE provider.thread_id = thread.thread_id AND provider.owner_node_id IS NULL
                      AND provider.provider IN ('claudeAgent', 'codex')
                      AND json_extract(provider.payload_json, '$.nativeThreadRef.strength') = 'strong'),
                   project.title
            FROM orchestration_v2_projection_threads thread
            JOIN projection_projects project ON project.project_id = thread.project_id
            WHERE thread.deleted_at IS NULL AND thread.archived_at IS NULL
              AND project.deleted_at IS NULL AND project.archived_at IS NULL
              AND json_extract(thread.payload_json, '$.lineage.relationshipToParent') IS NOT 'subagent'
              AND json_extract(thread.payload_json, '$.lineage.sideChat') IS NOT 1
              AND ((json_extract(thread.payload_json, '$.settledAt') IS NULL
                    AND json_extract(thread.payload_json, '$.settledOverride') IS NOT 'settled')
                   OR CAST(strftime('%s', thread.updated_at) AS INTEGER) >= ?)
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, Int64(Date().addingTimeInterval(-14 * 86400).timeIntervalSince1970))

        func text(_ column: Int32) -> String? {
            sqlite3_column_text(statement, column).map { String(cString: $0) }
        }

        let subagentRequests = threadsWithSubagentRequests(db)
        var chats: [Chat] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let id = text(0), let title = text(1), let root = text(3),
                let url = Self.threadURL(environmentID: environmentID, threadID: id)
            else { continue }

            let worktree = text(4)
            let branch = text(5)
            let cwd = worktree ?? root
            let links = decode([PRLink].self, text(8)) ?? []
            let pr =
                decode(PRLink.self, text(7)).flatMap { $0.isGitHub ? $0 : nil }
                ?? links.first { $0.isGitHub && $0.source != "stack-dismissed" }
                ?? decode(PRLink.self, text(9)).flatMap { $0.isGitHub ? $0 : nil }
            let nativeIDs = Set((decode([String?].self, text(12)) ?? []).compactMap { $0 })
            let listed = sqlite3_column_int(statement, 6) != 0
            var status = T3Status(hasRequest: sqlite3_column_int(statement, 10) != 0 || subagentRequests.contains(id), run: text(11))
            let waits = listed ? addWaits(to: &status, threadID: id, pullRequests: text(8), db) : []
            let state = status.state

            var agent = Agent(
                id: "t3:\(id)", kind: .t3, source: "T3 Code", name: title, state: state, detail: nil,
                lastActivity: text(2).flatMap(parseISO), prRepo: pr?.repository, prNumber: pr?.number,
                branches: branch.map { [$0] } ?? [],
                ticket: ticketID(in: folderName(cwd)) ?? branch.flatMap(ticketID(in:))
                    ?? ticketID(in: title),
                openURL: url, resumeCommand: nil, running: state != .idle, cwd: cwd,
                worktree: worktree.map(folderName)
            )
            agent.project = text(13)
            agent.waits = waits
            agent.ending = switch text(11) {
            case "completed": .done
            case "failed": .failed
            case "interrupted", "cancelled": .stopped
            default: nil
            }
            chats.append(Chat(agent: agent, listed: listed, nativeSessionIDs: nativeIDs))
        }
        return chats
    }

    // MARK: Status

    /// The threads with a subagent, at any depth, that asks you something.
    private func threadsWithSubagentRequests(_ db: OpaquePointer?) -> Set<String> {
        let parent = """
            CASE WHEN json_extract(thread.payload_json, '$.lineage.relationshipToParent') = 'subagent'
                 THEN json_extract(thread.payload_json, '$.lineage.parentThreadId') END
            """
        return Set(rows(db, """
            WITH RECURSIVE above(parent_id) AS (
                SELECT \(parent) FROM orchestration_v2_projection_runtime_requests request
                JOIN orchestration_v2_projection_threads thread ON thread.thread_id = request.thread_id
                WHERE request.status = 'pending' AND request.kind <> 'auth_refresh' AND thread.deleted_at IS NULL
                UNION
                SELECT \(parent) FROM above JOIN orchestration_v2_projection_threads thread ON thread.thread_id = above.parent_id
            )
            SELECT parent_id FROM above WHERE parent_id IS NOT NULL
            """, []).compactMap(\.first).compactMap { $0 })
    }

    /// What the thread waits for: other threads during its turn, or its own background work after it.
    private func addWaits(to status: inout T3Status, threadID: String, pullRequests: String?, _ db: OpaquePointer?) -> [AgentWait] {
        if status.run == "running" {
            status.waitsForThreads = waitsForThreads(threadID, db)
            return status.waitsForThreads ? [AgentWait(.thread)] : []
        }
        guard T3Status.canHaveBackground(run: status.run) else { return [] }

        var tasks: [T3Status.BackgroundTask] = []
        let stored = rows(db, """
            SELECT json_extract(provider.payload_json, '$.pendingBackgroundTasks')
            FROM orchestration_v2_projection_provider_threads provider
            JOIN orchestration_v2_projection_threads thread ON thread.thread_id = provider.thread_id
            WHERE provider.thread_id = ? AND provider.provider_thread_id = COALESCE(thread.active_provider_thread_id, provider.provider_thread_id)
            """, [threadID])
        for json in stored { tasks += decode([T3Status.BackgroundTask].self, json[0]) ?? [] }

        let known = Set(tasks.compactMap(\.taskId))
        let items = rows(db, """
            SELECT item.type, json_extract(item.payload_json, '$.nativeItemRef.nativeId')
            FROM orchestration_v2_projection_turn_items item
            LEFT JOIN orchestration_v2_projection_runs run ON run.run_id = item.run_id
            WHERE item.thread_id = ? AND item.type IN ('dynamic_tool', 'subagent')
              AND item.status IN ('pending', 'running', 'waiting') AND run.status IS NOT 'rolled_back'
              AND json_extract(item.payload_json, '$.input.persistent') IS NOT 1
            """, [threadID])
        for item in items where !(item[1].map(known.contains) ?? false) {
            tasks.append(T3Status.BackgroundTask(taskId: item[1], kind: item[0] == "subagent" ? "subagent" : "background_task"))
        }

        var waits = tasks.filter(\.holdsThread).map { AgentWait($0.kind == "subagent" ? .subagent : .job) }
        // A watched pull request holds the thread while its checks run. After that T3 doesn't count it as
        // working, but still wakes it when something happens to the pull request.
        for link in decode([WatchedPR].self, pullRequests) ?? [] where link.isWatched {
            if let pr = link.pr { waits.append(AgentWait(.pullRequest(pr))) }
            tasks.append(T3Status.BackgroundTask(kind: "monitor", awaited: link.watch?.checksPending != false))
        }
        status.background = tasks
        waits = waits.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element)
        guard tasks.contains(where: \.holdsThread) else { return waits }
        status.hasOpenPlan = !rows(db, """
            SELECT 1 FROM orchestration_v2_projection_plans plan
            JOIN orchestration_v2_projection_threads thread ON thread.thread_id = plan.thread_id
            WHERE plan.thread_id = ? AND plan.kind = 'proposed_plan' AND plan.status = 'active' AND thread.interaction_mode = 'plan'
            """, [threadID]).isEmpty
        return waits
    }

    private func waitsForThreads(_ threadID: String, _ db: OpaquePointer?) -> Bool {
        let active = rows(db, """
            SELECT item.type, json_extract(item.payload_json, '$.toolName'), json_extract(item.payload_json, '$.input.mode')
            FROM orchestration_v2_projection_turn_items item
            JOIN orchestration_v2_projection_runs run ON run.run_id = item.run_id
            WHERE item.thread_id = ? AND run.status = 'running' AND item.status IN ('running', 'waiting')
              AND item.type IN ('command_execution', 'dynamic_tool', 'subagent', 'file_change', 'file_search', 'web_search', 'compaction')
              AND NOT (item.type = 'subagent' AND json_extract(item.payload_json, '$.origin') IS 'app_owned')
            """, [threadID])
        return !active.isEmpty && active.allSatisfy { item in
            let tool = item[1]?.components(separatedBy: "__").last
            return item[0] == "dynamic_tool" && (tool == "t3_thread_wait" || (tool == "delegate_task" && item[2] == "wait"))
        }
    }

    private struct WatchedPR: Decodable {
        struct Watch: Decodable { let checksPending: Bool? }
        struct Snapshot: Decodable {
            let state, title, checksState, mergeability, reviewDecision: String?
            let isDraft: Bool?
        }
        let repository: String?
        let number: Int?
        let url: URL?
        let source: String?
        let watch: Watch?
        let snapshot: Snapshot?

        var isWatched: Bool { watch != nil && source != "stack-dismissed" && snapshot?.state != "merged" }

        /// While it's open: there's nothing to wait for after that.
        var pr: AgentWait.PR? {
            guard let repository, let number, let url, snapshot?.state.map({ $0 == "open" }) ?? true else { return nil }
            let review = snapshot?.reviewDecision?.lowercased()
            let isReady = snapshot?.isDraft == false && snapshot?.checksState == "passing" && snapshot?.mergeability == "mergeable"
                && watch?.checksPending != true && review != "changes_requested" && review != "review_required"
            return AgentWait.PR(repo: repository, number: number, title: snapshot?.title, url: url, isOwn: source == "created", isReady: isReady)
        }
    }

    /// Every row's columns as text. A query this T3 version can't answer gives none.
    private func rows(_ db: OpaquePointer?, _ sql: String, _ bindings: [String]) -> [[String?]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, value) in bindings.enumerated() { sqlite3_bind_text(statement, Int32(i + 1), value, -1, copy) }
        var rows: [[String?]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append((0..<sqlite3_column_count(statement)).map { column in
                sqlite3_column_text(statement, column).map { String(cString: $0) }
            })
        }
        return rows
    }

    /// Native session id → T3 thread link, for every live thread on this machine, subagents and side chats included.
    private func threadURLs(_ db: OpaquePointer?, environmentID: String) -> [String: URL] {
        let sql = """
            SELECT DISTINCT json_extract(provider.payload_json, '$.nativeThreadRef.nativeId'), thread.thread_id
            FROM orchestration_v2_projection_provider_threads provider
            JOIN orchestration_v2_projection_threads thread ON thread.thread_id = provider.thread_id
            WHERE thread.deleted_at IS NULL AND provider.owner_node_id IS NULL
              AND provider.provider IN ('claudeAgent', 'codex')
              AND json_extract(provider.payload_json, '$.nativeThreadRef.strength') = 'strong'
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [:] }
        defer { sqlite3_finalize(statement) }
        var urls: [String: URL] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let native = sqlite3_column_text(statement, 0).map({ String(cString: $0) }),
                  let thread = sqlite3_column_text(statement, 1).map({ String(cString: $0) }),
                  let url = Self.threadURL(environmentID: environmentID, threadID: thread)
            else { continue }
            urls[native] = url
        }
        return urls
    }

    private struct PRLink: Decodable {
        let repository: String
        let number: Int
        let url: URL
        let source: String?

        var isGitHub: Bool { url.host?.lowercased() == "github.com" }
    }

    private func decode<Value: Decodable>(_ type: Value.Type, _ json: String?) -> Value? {
        json.flatMap { try? JSONDecoder().decode(type, from: Data($0.utf8)) }
    }

    /// T3's desktop link, `t3code://threads/<environment>/<thread>`. Thread ids can hold `:` and
    /// even `%3A` (delegated tasks), so each part is encoded the way T3's own "Copy thread" link does:
    /// everything but letters, digits, `-` and `_`.
    static func threadURL(environmentID: String, threadID: String, host: String = "t3code://threads") -> URL? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        guard !environmentID.isEmpty, !threadID.isEmpty,
            let environment = environmentID.addingPercentEncoding(withAllowedCharacters: allowed),
            let thread = threadID.addingPercentEncoding(withAllowedCharacters: allowed)
        else { return nil }
        return URL(string: "\(host)/\(environment)/\(thread)")
    }

    /// An agent's link to a thread, `t3-thread://v2/<environment>/<thread>`, as the link T3's desktop app
    /// opens. Other links stay as they are.
    package static func desktopURL(for url: URL) -> URL {
        guard url.scheme == "t3-thread", url.host == "v2" else { return url }
        return URL(string: "t3code://threads" + url.path(percentEncoded: true)) ?? url
    }

    /// The link to a thread of this Mac's T3 Code.
    package static func threadURL(threadID: String) -> URL? {
        let environment = (try? String(contentsOf: defaultStateDirectory.appendingPathComponent("environment-id"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return environment.flatMap { threadURL(environmentID: $0, threadID: threadID) }
    }

    /// The same thread on T3's hosted app, which opens it in T3 Code or a browser; for Macs where
    /// nothing handles `t3code:` links, such as T3 running only as a web app.
    package static func hostedURL(for url: URL) -> URL? {
        guard url.scheme == "t3code", url.host == "threads" else { return nil }
        return URL(string: "https://app.t3.codes/threads" + url.path(percentEncoded: true))
    }
}
