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
            CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, title TEXT);
            CREATE TABLE orchestration_v2_projection_runtime_requests (thread_id TEXT, node_id TEXT, kind TEXT, status TEXT);
            CREATE TABLE orchestration_v2_projection_turn_items (thread_id TEXT, node_id TEXT, ordinal INTEGER, type TEXT,
                updated_at TEXT, payload_json TEXT);
            INSERT INTO orchestration_v2_projection_threads VALUES ('sync', 'Fix the sync job');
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
        try execute("INSERT INTO orchestration_v2_projection_turn_items VALUES ('sync', '\(node)', \(ordinal), '\(type)', '\(at)', '\(json)')")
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
            INSERT INTO orchestration_v2_projection_runtime_requests VALUES
                ('sync', 'answered', 'user_input', 'resolved'), ('sync', 'open', 'user_input', 'pending'), ('ceo', 'c', 'command', 'pending');
            """)
        let summaries = try T3Work(stateDirectory: dir.url).summaries(["sync", "ceo"])
        XCTAssertEqual(summaries["sync"]?.latest, "Found it")
        XCTAssertEqual(summaries["sync"]?.questions, [T3Work.Question(text: "Which lock?", options: ["Row", "Table"])])
        XCTAssertEqual(summaries["sync"]?.needsPermission, false)
        XCTAssertEqual(summaries["ceo"]?.needsPermission, true)
    }

    func testMissingStateThrowsAndTitlesAreFound() throws {
        XCTAssertThrowsError(try T3Work(stateDirectory: dir.url.appendingPathComponent("nothing")).summaries(["sync"]))
        XCTAssertEqual(try T3Work(stateDirectory: dir.url).title(of: "sync"), "Fix the sync job")
        XCTAssertNil(try T3Work(stateDirectory: dir.url).title(of: "gone"))
    }
}
