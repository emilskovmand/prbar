import XCTest
@testable import PRBarCore

final class ChangesTests: XCTestCase {
    private let store = Store(saved: nil)
    private let changes = Changes()

    private func update(prs: [PullRequest] = [], agents: [Agent] = []) -> [String] {
        store.prs = prs
        store.chatPRs = Set(prs.map { $0.key.lowercased() })
        store.localAgents = agents
        store.publish()
        return changes.update(store).map { "\($0.kind) \($0.title)" }
    }

    func testAgentsNotifyWhenTheirStateChanges() {
        XCTAssertEqual(update(agents: [makeAgent("a", state: .needsYou), makeAgent("b", state: .working)]), [], "already so at the start")
        XCTAssertEqual(update(agents: [makeAgent("a", state: .working), makeAgent("b", state: .needsYou)]), ["agentNeedsYou Agent needs you"])
        XCTAssertEqual(update(agents: [makeAgent("a"), makeAgent("b", state: .needsYou)]), ["agentFinished Agent finished"])
        XCTAssertEqual(update(agents: [makeAgent("a"), makeAgent("b", state: .needsYou), makeAgent("new", state: .needsYou)]), [])
    }

    func testPRsStayQuietUntilGitHubAnswered() {
        XCTAssertEqual(update(prs: [makePR(1)]), [])
        XCTAssertEqual(update(prs: [makePR(1, failed: 1)]), [])
    }

    func testPRsNotifyWhenTheyBreakOrGetReviewed() {
        store.loadDemo()  // counts as GitHub having answered
        _ = changes.update(store)
        XCTAssertEqual(update(prs: [makePR(1), makePR(2, mergeable: "CONFLICTING")]), [], "both are new")
        XCTAssertEqual(update(prs: [makePR(1, failed: 2), makePR(2, mergeable: "UNKNOWN")]), ["prBroken 2 checks failing"])
        XCTAssertEqual(update(prs: [makePR(1, failed: 3), makePR(2, mergeable: "CONFLICTING")]), [], "both were already broken")
        XCTAssertEqual(update(prs: [makePR(1, review: "APPROVED", mergeable: "CONFLICTING", failed: 1), makePR(2, mergeable: "CONFLICTING")]),
                       ["prBroken Merge conflicts", "prReviewed Approved"])
    }
}
