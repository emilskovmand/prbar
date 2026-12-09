import Foundation
import SQLite3

/// Reads Antigravity conversations, read-only: titles, folders and run status from
/// ~/.gemini/antigravity/conversation_summaries.db, and from each conversation's own database
/// whether a step waits on you. The agents a conversation starts (sub-conversations) are its subagents.
final class AntigravityAgents {
    private let dir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".gemini/antigravity")
    private let projectsDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".gemini/config/projects")

    /// While Antigravity runs, idle conversations are listed for this long after their last change.
    private let recentWindow: TimeInterval = 12 * 3600

    private struct Conversation {
        let id, title: String
        let preview: String
        let parentID: String?
        let updated: Date
        /// What Antigravity itself counts as running: not killed, and running or not fully idle.
        let running: Bool
        let workspaceURIs: String
        let projectID: String
    }

    func poll() -> [Agent] {
        // Agents run in Antigravity's language server: without it nothing runs, and the stored status may be stale.
        guard isRunning() else { waitingCache = [:]; return [] }
        let all = conversations(updatedSince: Date().addingTimeInterval(-recentWindow), limit: 200)
        let children = Dictionary(grouping: all.filter { $0.parentID != nil }, by: { $0.parentID! })
        let top = all.filter { $0.parentID == nil }.prefix(25)
        defer { waitingCache = waitingCache.filter { id, _ in all.contains { $0.id == id } } }
        return top.map { c in
            let tree = descendants(of: c.id, in: children)
            // Antigravity flags a conversation when it or one of its sub-conversations has a step waiting on you.
            let state: AgentState =
                ([c] + tree).contains(where: hasWaitingSteps) ? .needsYou
                : (c.running || tree.contains(where: \.running)) ? .working : .idle
            var agent = makeAgent(c, state: state, live: true)
            (agent.subagents, agent.finishedSubagents) = subagents(tree, of: c.id)
            return agent
        }
    }

    /// Conversations from the last two weeks, for opening the latest chat on a PR. State isn't read here.
    func history() -> [Agent] {
        conversations(updatedSince: Date().addingTimeInterval(-14 * 86400), limit: 400)
            .filter { $0.parentID == nil }
            .map { makeAgent($0, state: .idle, live: false) }
    }

    private func makeAgent(_ c: Conversation, state: AgentState, live: Bool) -> Agent {
        let cwd = folder(of: c)
        let worktree = cwd.flatMap(worktreeName(containing:))
        // Only a worktree's branch is the conversation's own; a shared checkout's is whatever was
        // checked out last, and a finished conversation's may have moved on since.
        let branch = live && worktree != nil ? cwd.flatMap(checkedOutBranch(in:)) : nil
        return Agent(
            id: "antigravity:\(c.id)", kind: .antigravity, source: "Antigravity", name: c.title, state: state,
            detail: c.preview.isEmpty || c.preview == c.title ? nil : oneLine(c.preview),
            lastActivity: c.updated, prRepo: nil, prNumber: nil,
            branches: branch.map { [$0] } ?? [],
            ticket: cwd.flatMap { ticketID(in: ($0 as NSString).lastPathComponent) } ?? branch.flatMap(ticketID(in:))
                ?? ticketID(in: c.title),
            openURL: nil, resumeCommand: nil, running: live && state != .idle, cwd: cwd, worktree: worktree
        )
    }

    // MARK: Summaries database

    private func conversations(updatedSince since: Date, limit: Int) -> [Conversation] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let path = dir.appendingPathComponent("conversation_summaries.db").path
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        sqlite3_busy_timeout(db, 250)

        // Times are stored as text like "2026-12-09 14:27:26.341248+00:00".
        let sql = """
            SELECT conversation_id, title, preview, parent_conversation_id,
                   (julianday(last_modified_time) - 2440587.5) * 86400.0,
                   (status = 'CASCADE_RUN_STATUS_RUNNING' OR not_fully_idle != 0),
                   workspace_uris, project_id
            FROM conversation_summaries
            WHERE killed = 0 AND (julianday(last_modified_time) - 2440587.5) * 86400.0 >= ?
            ORDER BY last_modified_time DESC
            LIMIT \(limit)
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, since.timeIntervalSince1970)

        func text(_ i: Int32) -> String {
            sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? ""
        }
        var result: [Conversation] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = text(0)
            // It names a file below, so only ids shaped like Antigravity's UUIDs.
            guard !id.isEmpty, id.allSatisfy({ $0.isHexDigit || $0 == "-" }) else { continue }
            let title = oneLine(text(1)), preview = text(2), parent = text(3)
            result.append(Conversation(
                id: id,
                title: title.isEmpty ? (preview.isEmpty ? "Untitled conversation" : oneLine(preview)) : title,
                preview: preview,
                parentID: parent.isEmpty ? nil : parent,
                updated: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
                running: sqlite3_column_int(stmt, 5) != 0,
                workspaceURIs: text(6),
                projectID: text(7)
            ))
        }
        return result
    }

    /// Every conversation below `id`, each once, nearest first.
    private func descendants(of id: String, in children: [String: [Conversation]]) -> [Conversation] {
        var result: [Conversation] = []
        var seen: Set<String> = [id]
        var queue = children[id] ?? []
        while !queue.isEmpty {
            let c = queue.removeFirst()
            guard seen.insert(c.id).inserted else { continue }
            result.append(c)
            queue += children[c.id] ?? []
        }
        return result
    }

    /// The running sub-conversations, the ones that finished in the last two minutes, and their parents,
    /// plus how many of them aren't running.
    private func subagents(_ tree: [Conversation], of rootID: String) -> ([Subagent], Int) {
        let now = Date()
        let byID = Dictionary(tree.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var shown = Set<String>()
        for c in tree where c.running || now.timeIntervalSince(c.updated) < 120 {
            var current: Conversation? = c
            while let x = current, shown.insert(x.id).inserted { current = x.parentID.flatMap { byID[$0] } }
        }
        let subs = tree.filter { shown.contains($0.id) }.map { c in
            Subagent(
                id: c.id, parentID: c.parentID == rootID ? nil : c.parentID, name: c.title, type: nil,
                running: c.running, startedAt: created(c), lastActivity: c.updated
            )
        }
        return (subs, tree.filter { !$0.running }.count)
    }

    private func created(_ c: Conversation) -> Date? {
        let db = dir.appendingPathComponent("conversations/\(c.id).db")
        return (try? db.resourceValues(forKeys: [.creationDateKey]))?.creationDate
    }

    // MARK: Conversation databases

    /// Per conversation: when its database last changed, and whether a step was waiting then.
    private var waitingCache: [String: (modified: Date, waiting: Bool)] = [:]

    /// A step waiting on you: a permission, or a plan or file to review.
    private func hasWaitingSteps(_ c: Conversation) -> Bool {
        let db = dir.appendingPathComponent("conversations/\(c.id).db")
        // Writes land in the -wal file until a checkpoint moves them into the database.
        let modified = [db, URL(fileURLWithPath: db.path + "-wal")]
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            .max()
        guard let modified else { return false }
        if let cached = waitingCache[c.id], cached.modified == modified { return cached.waiting }

        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(db.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return false }
        sqlite3_busy_timeout(handle, 250)
        var stmt: OpaquePointer?
        // 9 is CORTEX_STEP_STATUS_WAITING.
        guard sqlite3_prepare_v2(handle, "SELECT EXISTS (SELECT 1 FROM steps WHERE status = 9)", -1, &stmt, nil) == SQLITE_OK
        else { return false }
        defer { sqlite3_finalize(stmt) }
        let waiting = sqlite3_step(stmt) == SQLITE_ROW && sqlite3_column_int(stmt, 0) != 0
        waitingCache[c.id] = (modified, waiting)
        return waiting
    }

    // MARK: Folders

    /// The conversation's first workspace folder, else its project's first folder.
    private func folder(of c: Conversation) -> String? {
        firstFolder(in: c.workspaceURIs) ?? projectFolder(c.projectID)
    }

    private func firstFolder(in text: String) -> String? {
        guard let r = text.range(of: #"file://[^"\s,\]]+"#, options: .regularExpression),
              let url = URL(string: String(text[r])), url.isFileURL, !url.path.isEmpty else { return nil }
        return url.path
    }

    private var projectFolders: [String: (modified: Date, folder: String?)] = [:]

    /// From ~/.gemini/config/projects/<id>.json: a folder resource, or a git folder's.
    private func projectFolder(_ id: String) -> String? {
        guard !id.isEmpty, id != "outside-of-project", !id.contains("/"), !id.hasPrefix(".") else { return nil }
        let url = projectsDir.appendingPathComponent("\(id).json")
        guard let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        else { return nil }
        if let cached = projectFolders[id], cached.modified == modified { return cached.folder }
        let json = (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let resources = (json?["projectResources"] as? [String: Any])?["resources"] as? [[String: Any]] ?? []
        let folder = resources.lazy.compactMap { r in
            (r["folderUri"] as? String) ?? ((r["gitFolder"] as? [String: Any])?["folderUri"] as? String)
        }.compactMap(firstFolder(in:)).first
        projectFolders[id] = (modified, folder)
        return folder
    }

    /// The branch checked out in the git checkout `path` is in, read from its HEAD.
    private func checkedOutBranch(in path: String) -> String? {
        var dir = URL(fileURLWithPath: path).standardizedFileURL
        while dir.path != "/" {
            let git = dir.appendingPathComponent(".git")
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: git.path, isDirectory: &isDir) {
                var gitDir = git
                if !isDir.boolValue {
                    // A worktree's .git file says "gitdir: <main checkout>/.git/worktrees/<name>".
                    guard let link = try? String(contentsOf: git, encoding: .utf8),
                          let line = link.split(separator: "\n").first, line.hasPrefix("gitdir: ") else { return nil }
                    let target = String(line.dropFirst("gitdir: ".count)).trimmingCharacters(in: .whitespaces)
                    gitDir = URL(fileURLWithPath: target, relativeTo: dir).standardizedFileURL
                }
                guard let head = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8)
                else { return nil }
                let ref = head.trimmingCharacters(in: .whitespacesAndNewlines)
                return ref.hasPrefix("ref: refs/heads/") ? String(ref.dropFirst("ref: refs/heads/".count)) : nil
            }
            dir.deleteLastPathComponent()
        }
        return nil
    }

    // MARK: Language server

    /// A language server Antigravity started is alive: each one writes daemon/<name>.json with its pid.
    private func isRunning() -> Bool {
        let daemon = dir.appendingPathComponent("daemon")
        let files = (try? FileManager.default.contentsOfDirectory(at: daemon, includingPropertiesForKeys: nil)) ?? []
        return files.contains { file in
            guard file.pathExtension == "json",
                  let data = try? Data(contentsOf: file),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pid = (json["pid"] as? NSNumber)?.int32Value, pid > 0 else { return false }
            return kill(pid, 0) == 0 || errno == EPERM
        }
    }
}
