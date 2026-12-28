import XCTest
@testable import PRBarCore

final class SessionHistoryTests: XCTestCase {
    func testPicksUpWhatIsAppendedLater() throws {
        let dir = try TemporaryDirectory()
        let project = dir.url.appendingPathComponent("-tmp-app")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let file = project.appendingPathComponent("session-1.jsonl")
        try #"{"type":"user","cwd":"/tmp/bli-1234-sync","entrypoint":"cli"}"#.appending("\n")
            .write(to: file, atomically: true, encoding: .utf8)

        let history = SessionHistory(projects: dir.url)
        XCTAssertTrue(history.poll().isEmpty, "no title or PR yet")

        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((#"{"type":"ai-title","aiTitle":"Fix the sync job"}"# + "\n"
            + #"{"type":"pr-link","prNumber":41,"prRepository":"Acme/Shop"}"# + "\n"
            + #"{"type":"pr-link","prNumber":42,"prRepository":"acme/shop"}"# + "\n").utf8))
        try handle.close()
        // Modification dates are coarse; make sure this one differs from the first poll's.
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: file.path)

        let agents = history.poll()
        XCTAssertEqual(agents.count, 1)
        let agent = try XCTUnwrap(agents.first)
        XCTAssertEqual(agent.id, "session-1")
        XCTAssertEqual(agent.name, "Fix the sync job")
        XCTAssertEqual(agent.prNumber, 42)
        XCTAssertEqual(agent.prRepo, "acme/shop")
        XCTAssertEqual(agent.ticket, "bli-1234")
        XCTAssertEqual(agent.cwd, "/tmp/bli-1234-sync")
        XCTAssertFalse(agent.running)
        XCTAssertEqual(history.openedPRs, ["acme/shop#41", "acme/shop#42"])
    }
}
