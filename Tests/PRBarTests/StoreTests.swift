import XCTest
@testable import PRBarCore

final class StoreTests: XCTestCase {
    func testSessionsT3RunsOpenInT3() {
        let store = Store(saved: nil)
        let url = URL(string: "t3code://threads/env/thread%3Achild")!
        store.t3ThreadURLs = ["session-child": url, "codex-thread": url]

        let routed = store.openedWhereItRuns(makeAgent("session-child"))
        XCTAssertEqual(routed.kind, .t3)
        XCTAssertEqual(routed.openURL, url)
        XCTAssertEqual(store.openedWhereItRuns(makeAgent("codex-thread", kind: .codex)).kind, .t3)
        // Everything else opens where it did.
        XCTAssertEqual(store.openedWhereItRuns(makeAgent("terminal-session")).kind, .local)
    }

    func testOnlyListsPRsWorkedOnFromThisMac() {
        let store = Store(saved: nil)
        store.prs = [makePR(1), makePR(2, failed: 1), makePR(3, draft: true), makePR(4, repo: "Acme/API")]
        store.localAgents = [makeAgent(state: .working, prRepo: "acme/shop", prNumber: 1)]
        store.chatPRs = ["acme/shop#3", "acme/api#4"]
        store.publish()

        XCTAssertEqual(store.ready.map(\.pr.number), [1, 4])
        XCTAssertEqual(store.drafts.map(\.pr.number), [3])
        XCTAssertEqual(store.counts, Store.Counts(ready: 2, drafts: 1, agentsRunning: 1), "#2 fails, but elsewhere")
    }

    func testAPRStaysListedAfterItsChatIsGone() throws {
        let dir = try TemporaryDirectory()
        try checkStaysListed(.file(dir.url.appendingPathComponent("prbar/local-prs.json")))

        #if os(macOS)
        let suite = "prbar-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try checkStaysListed(.defaults(defaults))
        #endif
    }

    private func checkStaysListed(_ saved: SavedPRs) throws {
        let store = Store(saved: saved)
        store.prs = [makePR(1), makePR(2)]
        store.localAgents = [makeAgent(prRepo: "acme/shop", prNumber: 1)]
        store.publish()

        let relaunched = Store(saved: saved)
        relaunched.publish()  // GitHub hasn't answered yet, which must not forget anything
        relaunched.prs = [makePR(1), makePR(2)]
        relaunched.publish()
        XCTAssertEqual(relaunched.ready.map(\.pr.number), [1])

        relaunched.prs = [makePR(2)]
        relaunched.publish()
        XCTAssertTrue(relaunched.localPRs.isEmpty, "GitHub no longer lists it")
    }
}
