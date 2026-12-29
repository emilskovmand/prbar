import SQLite3
import XCTest
@testable import PRBar
@testable import PRBarCore

/// Reads agents' work out of a made-up T3 Code state database shaped like `statev2.sqlite`.
final class T3WorkTests: XCTestCase {
    private var dir: TemporaryDirectory!

    override func setUpWithError() throws {
        dir = try TemporaryDirectory()
        try execute("""
            CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, title TEXT, payload_json TEXT, deleted_at TEXT, archived_at TEXT);
            CREATE TABLE orchestration_v2_projection_runs (thread_id TEXT, requested_at TEXT, run_id TEXT, completed_at TEXT);
            CREATE TABLE orchestration_v2_projection_messages (thread_id TEXT, role TEXT, created_at TEXT, payload_json TEXT);
            CREATE TABLE orchestration_v2_projection_runtime_requests (thread_id TEXT, node_id TEXT, kind TEXT, status TEXT,
                runtime_request_id TEXT, created_at TEXT, resolved_at TEXT, payload_json TEXT);
            CREATE TABLE orchestration_v2_projection_turn_items (thread_id TEXT, node_id TEXT, ordinal INTEGER, type TEXT,
                updated_at TEXT, payload_json TEXT, run_id TEXT);
            INSERT INTO orchestration_v2_projection_threads VALUES ('sync', 'Fix the sync job', '{}', NULL, NULL),
                ('child', 'Review', '{"lineage": {"relationshipToParent": "subagent", "parentThreadId": "sync"}}', NULL, NULL);
            """)
    }

    private func execute(_ sql: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open(dir.url.appendingPathComponent("statev2.sqlite").path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }

    private func item(_ ordinal: Int, _ type: String, second: Int, node: String = "n", _ payload: String) throws {
        let json = payload.replacingOccurrences(of: "'", with: "''")
        let at = String(format: "2026-12-28T10:00:%02d.000Z", second)
        try execute("INSERT INTO orchestration_v2_projection_turn_items (thread_id, node_id, ordinal, type, updated_at, payload_json) VALUES ('sync', '\(node)', \(ordinal), '\(type)', '\(at)', '\(json)')")
    }

    private func image(_ name: String) throws -> String {
        let file = dir.url.appendingPathComponent(name)
        try Data([1]).write(to: file)
        return file.path
    }

    func testNewestScreenshotsComeFirstAndMissingFilesAreLeftOut() throws {
        let first = try image("1.png"), second = try image("2.png")
        try item(1, "dynamic_tool", second: 1, #"{"toolName": "Read", "input": {"file_path": "\#(first)"}}"#)
        try item(2, "assistant_message", second: 2, #"{"text": "Here it is: ![shot](\#(second))"}"#)
        try item(3, "dynamic_tool", second: 3, #"{"toolName": "Read", "input": {"file_path": "\#(dir.url.path)/gone.png"}}"#)

        let work = T3Work(stateDirectory: dir.url)
        XCTAssertEqual(try work.summaries(["sync"])["sync"]?.shots.map(\.path), [second, first])

        // The agent saves over the first file: it's the newest now, and counts as another screenshot.
        let before = try XCTUnwrap(work.summaries(["sync"])["sync"]?.shots.last)
        try item(4, "dynamic_tool", second: 4, #"{"toolName": "Read", "input": {"file_path": "\#(first)"}}"#)
        let shots = try XCTUnwrap(work.summaries(["sync"])["sync"]?.shots)
        XCTAssertEqual(shots.map(\.path), [first, second])
        XCTAssertNotEqual(shots[0].id, before.id)
    }

    func testImagePaths() {
        XCTAssertEqual(T3Work.imagePaths(in: #"{"text":"ran a/b on /Users/me/My App/x.png and (/tmp/y.jpeg)"}"#), ["/Users/me/My App/x.png", "/tmp/y.jpeg"])
        XCTAssertEqual(T3Work.imagePaths(in: #"{"text":"https://site.com/Users/x.png $S/tmp/x.png /tmp/x.pngs"}"#), [])
        XCTAssertEqual(T3Work.imagePaths(in: #"{"file_path":"/Users/me/.t3/userdata/attachments/sent-by-you.png"}"#), [], "pictures you sent aren't the agent's work")
    }

    func testLastWordsAndOpenRequests() throws {
        try item(1, "assistant_message", second: 1, #"{"text": "Looking"}"#)
        try item(2, "assistant_message", second: 2, #"{"text": "Found it"}"#)
        try item(3, "user_input_request", second: 3, node: "answered", #"{"questions": [{"question": "Old?", "options": []}]}"#)
        try item(4, "user_input_request", second: 4, node: "open", #"{"questions": [{"question": "Which lock?", "options": [{"label": "Row"}, {"label": "Table"}]}]}"#)
        try execute("""
            INSERT INTO orchestration_v2_projection_runtime_requests (thread_id, node_id, kind, status, runtime_request_id, payload_json) VALUES
                ('sync', 'answered', 'user_input', 'resolved', 'r1', '{"answers": {"Old?": "Yes", "Both?": ["A", "B"]}}'),
                ('sync', 'open', 'user_input', 'pending', 'r2', '{}'), ('ceo', 'c', 'command', 'pending', 'r3', '{}');
            """)
        let summaries = try T3Work(stateDirectory: dir.url).summaries(["sync", "ceo"])
        XCTAssertEqual(summaries["sync"]?.latest, "Found it")
        XCTAssertEqual(summaries["sync"]?.questions, [QuestionSet(id: "r2", threadID: "sync", title: "Fix the sync job", questions: [
            .init(id: "Which lock?", text: "Which lock?", options: [.init(label: "Row"), .init(label: "Table")]),
        ], isRequest: true)])
        let work = T3Work(stateDirectory: dir.url)
        XCTAssertNil(try work.answers(to: "r2"), "still open")
        XCTAssertEqual(try work.answers(to: "r1"), ["Old?": QuestionAnswer(text: "Yes"), "Both?": QuestionAnswer(picked: ["A", "B"])])
        XCTAssertEqual(summaries["sync"]?.needsPermission, false)
        XCTAssertEqual(summaries["ceo"]?.needsPermission, true)
    }

    func testFindsWhatYouAnsweredInT3CodeButNotWhatAgentsAnswered() throws {
        for (i, request) in ["mine", "theirs", "old"].enumerated() {
            try item(i, "user_input_request", second: 1, node: request, #"{"questions": [{"question": "Which lock?", "options": [{"label": "Row"}]}]}"#)
            try execute("""
                INSERT INTO orchestration_v2_projection_runtime_requests VALUES ('sync', '\(request)', 'user_input', 'resolved', '\(request)',
                    '2026-12-28T10:00:01.000Z', '2026-12-28T1\(request == "old" ? 0 : 1):00:0\(i).000Z', '{"answers": {"Which lock?": "Row"}}');
                """)
        }
        try execute("""
            INSERT INTO orchestration_v2_projection_runs VALUES ('boss', '2026-12-28T10:30:00.000Z', 'run', NULL), ('x', '2026-12-28T09:00:00.000Z', 'before', '2026-12-28T10:00:00.000Z');
            INSERT INTO orchestration_v2_projection_turn_items (thread_id, type, updated_at, run_id, payload_json) VALUES
                ('boss', 'dynamic_tool', '2026-12-28T11:00:01.000Z', 'run', '{"toolName": "mcp__t3-code__t3_pending_request", "input": {"action": "respond", "requestId": "theirs"}}'),
                ('boss', 'dynamic_tool', '2026-12-28T11:00:01.000Z', 'run', '{"toolName": "mcp__t3-code__t3_pending_request", "input": {"action": "read", "requestId": "mine"}}');
            """)
        let work = T3Work(stateDirectory: dir.url)
        let start = try XCTUnwrap(parseISO("2026-12-28T10:30:00.000Z")), end = try XCTUnwrap(parseISO("2026-12-28T12:00:00.000Z"))
        let answered = try work.answered(from: start, to: end, except: { _ in false })
        XCTAssertEqual(answered.map(\.set.id), ["mine", "theirs"])
        XCTAssertEqual(answered.map(\.maybeByAgent), [false, true])
        XCTAssertEqual(answered.first?.answers, ["Which lock?": QuestionAnswer(text: "Row")])
        XCTAssertEqual(try work.answered(from: start, to: end, except: { $0 == "mine" }).map(\.set.id), ["theirs"])
    }

    func testTellsYourMessagesFromThoseOfAgents() throws {
        try execute("""
            INSERT INTO orchestration_v2_projection_messages VALUES
                ('sync', 'user', '2026-12-28T10:00:00.000Z', '{"createdBy": "user", "creationSource": "web"}'),
                ('sync', 'user', '2026-12-28T11:00:00.000Z', '{"createdBy": "agent", "creationSource": "mcp"}'),
                ('sync', 'user', '2026-12-28T12:00:00.000Z', '{"createdBy": "user", "creationSource": "server"}');
            """)
        let work = T3Work(stateDirectory: dir.url)
        XCTAssertEqual(try work.lastWroteYourself(in: "sync"), parseISO("2026-12-28T10:00:00.000Z"))
        XCTAssertNil(try work.lastWroteYourself(in: "child"))
    }

    func testASubagentBelongsToTheThreadYouSee() throws {
        let work = T3Work(stateDirectory: dir.url)
        XCTAssertEqual(try work.owner(of: "child")?.thread, "sync")
        XCTAssertEqual(try work.owner(of: "sync")?.title, "Fix the sync job")
        XCTAssertNil(try work.owner(of: "gone"))
        XCTAssertTrue(try work.isOpen("sync"))
        XCTAssertFalse(try work.isOpen("gone"))
    }

    func testMissingStateThrowsAndTitlesAreFound() throws {
        XCTAssertThrowsError(try T3Work(stateDirectory: dir.url.appendingPathComponent("nothing")).summaries(["sync"]))
        XCTAssertEqual(try T3Work(stateDirectory: dir.url).title(of: "sync"), "Fix the sync job")
        XCTAssertNil(try T3Work(stateDirectory: dir.url).title(of: "gone"))
    }

    private func request(_ id: String, _ kind: String, _ status: String, created: Int, resolved: Int? = nil, decision: String? = nil, thread: String = "sync") throws {
        func at(_ second: Int) -> String { String(format: "2026-12-28T10:00:%02d.000Z", second) }
        try execute("DELETE FROM orchestration_v2_projection_runtime_requests WHERE runtime_request_id = '\(id)'")
        try execute("""
            INSERT INTO orchestration_v2_projection_runtime_requests VALUES ('\(thread)', 'n', '\(kind)', '\(status)', '\(id)', '\(at(created))',
                \(resolved.map { "'\(at($0))'" } ?? "NULL"), '\(decision.map { #"{"decision": "\#($0)"}"# } ?? "{}")')
            """)
    }

    func testHowARequestWasDealtWith() throws {
        let work = T3Work(stateDirectory: dir.url)
        try request("r", "command", "pending", created: 5, thread: "child")
        let summary = try XCTUnwrap(work.summaries(["sync"])["sync"])
        XCTAssertEqual(summary.requests, ["r"], "also a subagent's")
        XCTAssertTrue(summary.needsPermission)

        let watched = CEONews.Watched(agent: "t3:sync", title: "Sync", since: parseISO("2026-12-28T10:00:10.000Z")!, requests: ["r"])
        XCTAssertNil(try work.outcome(of: watched))
        for (kind, status, decision, outcome) in [
            ("command", "resolved", "accept", CEONews.Outcome.approved), ("command", "resolved", "acceptForSession", .approved),
            ("file-change", "resolved", "decline", .denied), ("user_input", "resolved", nil, .answered), ("command", "cancelled", nil, .handled),
        ] as [(String, String, String?, CEONews.Outcome)] {
            try request("r", kind, status, created: 5, resolved: 20, decision: decision, thread: "child")
            XCTAssertEqual(try work.outcome(of: watched), outcome)
        }
    }

    /// A message from before PRBar remembered the request goes by the time it was written.
    func testOldMessagesGoByTime() throws {
        let work = T3Work(stateDirectory: dir.url)
        let watched = CEONews.Watched(agent: "t3:sync", title: "Sync", since: parseISO("2026-12-28T10:00:10.000Z")!)
        try request("earlier", "command", "resolved", created: 1, resolved: 3, decision: "decline")
        XCTAssertNil(try work.outcome(of: watched))
        try request("r", "command", "resolved", created: 5, resolved: 20, decision: "accept")
        try request("later", "command", "resolved", created: 30, resolved: 40, decision: "decline")
        XCTAssertEqual(try work.outcome(of: watched), .approved)
    }

    func testAFinishedThreadIsHandledWhenItGoesOn() throws {
        let work = T3Work(stateDirectory: dir.url)
        let watched = CEONews.Watched(agent: "t3:sync", title: "Sync", since: parseISO("2026-12-28T10:00:10.000Z")!)
        try execute("INSERT INTO orchestration_v2_projection_runs (thread_id, requested_at) VALUES ('sync', '2026-12-28T10:00:05.000Z')")
        XCTAssertNil(try work.outcome(of: watched))
        try execute("INSERT INTO orchestration_v2_projection_runs (thread_id, requested_at) VALUES ('sync', '2026-12-28T10:00:15.000Z')")
        XCTAssertEqual(try work.outcome(of: watched), .handled)
        try execute("DELETE FROM orchestration_v2_projection_runs; UPDATE orchestration_v2_projection_threads SET payload_json = '{\"settledAt\": \"now\"}'")
        XCTAssertEqual(try work.outcome(of: watched), .handled)
    }
}
