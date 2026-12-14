import XCTest
@testable import PRBar

final class StoreTests: XCTestCase {
    func testSessionsT3RunsOpenInT3() {
        let store = Store()
        let url = URL(string: "t3code://threads/env/thread%3Achild")!
        store.t3ThreadURLs = ["session-child": url, "codex-thread": url]

        let routed = store.openedWhereItRuns(makeAgent("session-child"))
        XCTAssertEqual(routed.kind, .t3)
        XCTAssertEqual(routed.openURL, url)
        XCTAssertEqual(store.openedWhereItRuns(makeAgent("codex-thread", kind: .codex)).kind, .t3)
        // Everything else opens where it did.
        XCTAssertEqual(store.openedWhereItRuns(makeAgent("terminal-session")).kind, .local)
        XCTAssertEqual(store.openedWhereItRuns(makeAgent("session-child", kind: .cloud)).kind, .cloud)
    }

    func testNoCloudLoginIsNotAnError() {
        let store = Store()
        store.applyCloud(.success([makeAgent("cloud", kind: .cloud)]))
        store.applyCloud(.failure(CloudAgents.Failure.noLogin))
        XCTAssertNil(store.cloudError)
        XCTAssertTrue(store.cloudAgents.isEmpty)
    }

    func testCloudSessionsStayThroughShortOutagesButNotLongOnes() {
        let store = Store()
        let start = Date()
        store.applyCloud(.success([makeAgent("cloud", kind: .cloud)]), now: start)
        store.applyCloud(.failure(CloudAgents.Failure.http(502)), now: start.addingTimeInterval(60))
        XCTAssertEqual(store.cloudError, "HTTP 502")
        XCTAssertEqual(store.cloudAgents.count, 1)
        store.applyCloud(.failure(CloudAgents.Failure.http(502)), now: start.addingTimeInterval(700))
        XCTAssertTrue(store.cloudAgents.isEmpty, "stale after 10 minutes")
    }
}
