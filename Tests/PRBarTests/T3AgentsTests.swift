import SQLite3
import XCTest
@testable import PRBar

/// Reads a made-up T3 Code state database shaped like `statev2.sqlite`.
final class T3AgentsTests: XCTestCase {
    private var dir: URL!
    private let environment = "9fcd9421-7c7b-4c25-b562-27a8687e654a"
    /// A delegated task's thread id: it holds `:` and an already encoded `%3A`.
    private let delegatedThread = "thread:delegated-task:command%3Amcp%3Aparent%3Adelegate-task%3Achild"

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try environment.write(to: dir.appendingPathComponent("environment-id"), atomically: true, encoding: .utf8)

        let now = isoFormatter.string(from: Date())
        try execute("""
            CREATE TABLE projection_projects (project_id TEXT, workspace_root TEXT, deleted_at TEXT, archived_at TEXT);
            CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, project_id TEXT, title TEXT, updated_at TEXT,
                payload_json TEXT, deleted_at TEXT, archived_at TEXT);
            CREATE TABLE orchestration_v2_projection_runtime_requests (thread_id TEXT, status TEXT);
            CREATE TABLE orchestration_v2_projection_runs (thread_id TEXT, status TEXT, ordinal INTEGER);
            CREATE TABLE orchestration_v2_projection_provider_threads (thread_id TEXT, provider TEXT, owner_node_id TEXT, payload_json TEXT);
            INSERT INTO projection_projects VALUES ('p1', '/tmp/app', NULL, NULL);
            INSERT INTO orchestration_v2_projection_threads VALUES
                ('parent-uuid', 'p1', 'Fix the sync job', '\(now)', '{"branch": "bli-1234-sync"}', NULL, NULL),
                ('\(delegatedThread)', 'p1', 'Delegated review', '\(now)',
                 '{"lineage": {"relationshipToParent": "subagent", "parentThreadId": "parent-uuid"}}', NULL, NULL),
                ('gone', 'p1', 'Deleted chat', '\(now)', '{}', '\(now)', NULL);
            INSERT INTO orchestration_v2_projection_runs VALUES ('parent-uuid', 'running', 1);
            INSERT INTO orchestration_v2_projection_provider_threads VALUES
                ('parent-uuid', 'claudeAgent', NULL, '{"nativeThreadRef": {"nativeId": "session-parent", "strength": "strong"}}'),
                ('\(delegatedThread)', 'claudeAgent', NULL, '{"nativeThreadRef": {"nativeId": "session-child", "strength": "strong"}}'),
                ('parent-uuid', 'codex', NULL, '{"nativeThreadRef": {"nativeId": "weak-guess", "strength": "weak"}}'),
                ('parent-uuid', 'claudeAgent', 'other-machine', '{"nativeThreadRef": {"nativeId": "remote", "strength": "strong"}}'),
                ('gone', 'claudeAgent', NULL, '{"nativeThreadRef": {"nativeId": "session-gone", "strength": "strong"}}');
            """)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func execute(_ sql: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open(dir.appendingPathComponent("statev2.sqlite").path, &db), SQLITE_OK)
        var error: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &error) != SQLITE_OK {
            XCTFail(error.map { String(cString: $0) } ?? "sqlite error")
        }
    }

    func testListsTopLevelChatsWithTheirLink() {
        let snapshot = T3Agents(stateDirectory: dir).poll()
        XCTAssertEqual(snapshot.chats.map(\.agent.name), ["Fix the sync job"])
        let chat = snapshot.chats[0]
        XCTAssertEqual(chat.agent.state, .working)
        XCTAssertEqual(chat.agent.ticket, "bli-1234")
        XCTAssertEqual(chat.nativeSessionIDs, ["session-parent"])
        XCTAssertEqual(chat.agent.openURL?.absoluteString, "t3code://threads/\(environment)/parent-uuid")
    }

    /// The bug: T3's delegated subagent threads aren't listed as chats, so their Claude sessions showed
    /// up as plain local agents that couldn't be opened. Every live session now maps to its thread.
    func testMapsEverySessionT3RunsToItsThread() {
        let urls = T3Agents(stateDirectory: dir).poll().threadURLs
        XCTAssertEqual(Set(urls.keys), ["session-parent", "session-child"])
        XCTAssertEqual(urls["session-child"]?.absoluteString,
                       "t3code://threads/\(environment)/thread%3Adelegated-task%3Acommand%253Amcp%253Aparent%253Adelegate-task%253Achild")
    }

    func testLinkPartsDecodeBackToTheIDs() throws {
        let url = try XCTUnwrap(T3Agents.threadURL(environmentID: environment, threadID: "a.b~c:d%3Ae f"))
        // T3's own links encode `.` and `~` too, and its hosted route only allows letters, digits, `-`, `_` and `%`.
        XCTAssertEqual(url.absoluteString, "t3code://threads/\(environment)/a%2Eb%7Ec%3Ad%253Ae%20f")
        let parts = url.path(percentEncoded: true).split(separator: "/").map { String($0).removingPercentEncoding }
        XCTAssertEqual(parts, [environment, "a.b~c:d%3Ae f"])
        XCTAssertNil(T3Agents.threadURL(environmentID: "", threadID: "x"))
    }

    func testHostedFallbackKeepsTheEncodedPath() throws {
        let url = try XCTUnwrap(T3Agents.threadURL(environmentID: environment, threadID: delegatedThread))
        XCTAssertEqual(T3Agents.hostedURL(for: url)?.absoluteString,
                       "https://app.t3.codes/threads/\(environment)/thread%3Adelegated-task%3Acommand%253Amcp%253Aparent%253Adelegate-task%253Achild")
        XCTAssertNil(T3Agents.hostedURL(for: URL(string: "codex://threads/x")!))
    }

    func testMissingStateIsEmpty() {
        let snapshot = T3Agents(stateDirectory: dir.appendingPathComponent("nothing")).poll()
        XCTAssertTrue(snapshot.chats.isEmpty)
        XCTAssertTrue(snapshot.threadURLs.isEmpty)
    }

    func testHostedByT3OpensTheThread() {
        let local = Agent(id: "session-child", kind: .local, source: "t3-code", name: "Delegated review", state: .working,
                          detail: nil, lastActivity: nil, prRepo: nil, prNumber: nil, branches: [], ticket: nil,
                          openURL: nil, resumeCommand: "claude --resume session-child", hasCodeChanges: true)
        let url = URL(string: "t3code://threads/e/t")!
        let routed = local.hostedByT3(at: url)
        XCTAssertEqual(routed.kind, .t3)
        XCTAssertEqual(routed.source, "T3 Code")
        XCTAssertEqual(routed.openURL, url)
        XCTAssertEqual(ChatOpener.destination(for: routed), "Opens in T3 Code")
        // What PRBar learned from the session itself stays.
        XCTAssertEqual(routed.id, local.id)
        XCTAssertTrue(routed.hasCodeChanges)
        XCTAssertEqual(routed.state, .working)
    }
}
