import XCTest
@testable import PRBarCore

final class SnapshotTests: XCTestCase {
    private func decoded(_ store: Store) throws -> [String: Any] {
        let report = try JSONSerialization.jsonObject(with: Report.state(of: store).line()) as? [String: Any]
        return try XCTUnwrap(report?["state"] as? [String: Any])
    }

    func testRefersFromAgentsToPRsAndBack() throws {
        let store = Store(saved: nil)
        store.prs = [makePR(1, failed: 1), makePR(2, draft: true)]
        var agent = makeAgent("a", state: .needsYou, prRepo: "acme/shop", prNumber: 1, lastActivity: Date(timeIntervalSince1970: 0))
        agent.subagents = [Subagent(id: "s", parentID: nil, name: "Look", type: "Explore", running: true, startedAt: nil,
                                    lastActivity: nil, watching: true)]
        store.localAgents = [agent]
        store.chatPRs = ["acme/shop#2"]
        store.publish()

        let json = try decoded(store)
        let ready = try XCTUnwrap(json["ready"] as? [[String: Any]])
        XCTAssertEqual(ready.map { ($0["pr"] as? [String: Any])?["key"] as? String }, ["acme/shop#1"])
        XCTAssertEqual((ready[0]["pr"] as? [String: Any])?["ci"] as? String, "failing")
        XCTAssertEqual(ready[0]["agents"] as? [String], ["a"])
        XCTAssertEqual((json["drafts"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(json["yourTurn"] as? [String], ["a"])
        XCTAssertEqual((json["counts"] as? [String: Any])?["failing"] as? Int, 1)

        let chat = try XCTUnwrap((json["agents"] as? [[String: Any]])?.first)
        XCTAssertEqual(chat["pr"] as? String, "acme/shop#1")
        XCTAssertEqual(chat["state"] as? String, "needsYou")
        XCTAssertEqual(chat["kind"] as? String, "local")
        XCTAssertEqual(chat["lastActivity"] as? String, "1970-01-01T00:00:00Z")
        XCTAssertEqual((chat["subagents"] as? [[String: Any]])?.first?["activity"] as? String, "watching")
    }

    /// The watch command only prints when the bytes differ, and every line has to be one line.
    func testIsOneLineAndStable() throws {
        let store = Store(saved: nil)
        store.loadDemo()
        let line = try Report.state(of: store).line()
        XCTAssertEqual(line, try Report.state(of: store).line())
        XCTAssertEqual(line.firstIndex(of: UInt8(ascii: "\n")), line.count - 1)
    }
}
