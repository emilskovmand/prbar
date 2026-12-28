import XCTest
@testable import PRBar
@testable import PRBarCore

final class AgentsWindowTests: XCTestCase {
    func testGroupsByState() {
        func linked(_ id: String, _ state: AgentState, subagentRunning: Bool = false) -> Store.LinkedAgent {
            var agent = makeAgent(id, state: state)
            if subagentRunning {
                agent.subagents = [Subagent(id: "s", parentID: nil, name: "s", type: nil, running: true, startedAt: nil, lastActivity: nil)]
            }
            return Store.LinkedAgent(agent: agent, pr: nil)
        }
        let groups = AgentsView.Groups([
            linked("asks", .needsYou), linked("busy", .working), linked("waits", .watching), linked("done", .idle),
            linked("delegating", .idle, subagentRunning: true),
        ])
        XCTAssertEqual(groups.needsYou.map(\.id), ["asks"])
        XCTAssertEqual(groups.working.map(\.id), ["busy", "waits", "delegating"])
        XCTAssertEqual(groups.idle.map(\.id), ["done"])
    }

    func testSDKSessionsAreOnlyCounted() {
        func sdk(_ id: String, _ state: AgentState) -> Store.LinkedAgent {
            var agent = makeAgent(id, state: state)
            agent.source = "SDK"
            return Store.LinkedAgent(agent: agent, pr: nil)
        }
        let groups = AgentsView.Groups([sdk("a", .working), sdk("b", .watching), sdk("c", .idle)])
        XCTAssertTrue(groups.isEmpty)
        XCTAssertEqual(groups.sdkRunning, 2)
    }

    func testArrowKeysGoThroughTheScreenshots() {
        let shots = ["new", "older", "oldest"].map { T3Work.Shot(path: "/\($0).png", at: nil) }
        XCTAssertEqual(WorkViewer.move(from: nil, by: 1, in: shots), shots[1].id)
        XCTAssertEqual(WorkViewer.move(from: shots[1].id, by: 1, in: shots), shots[2].id)
        XCTAssertEqual(WorkViewer.move(from: shots[2].id, by: 1, in: shots), shots[2].id)
        XCTAssertNil(WorkViewer.move(from: shots[1].id, by: -1, in: shots), "back at the newest")
        XCTAssertNil(WorkViewer.move(from: nil, by: -1, in: shots))
        XCTAssertNil(WorkViewer.move(from: nil, by: 1, in: []))
    }

    /// The CEO is a Claude Code session on this Mac too, but it has its own chat in the window.
    func testTheCEOIsNotListedAsAnAgent() {
        let store = Store(saved: nil)
        var ceo = makeAgent("ceo", state: .working)
        ceo.cwd = ceoFolder.path
        store.localAgents = [ceo, makeAgent("other", state: .working)]
        store.publish()
        XCTAssertEqual(store.agents.map(\.id), ["other"])
    }

    func testThreadLinksOpenInTheDesktopApp() {
        XCTAssertEqual(T3Agents.desktopURL(for: URL(string: "t3-thread://v2/env/mcp%3Alaunch%3A1")!).absoluteString,
                       "t3code://threads/env/mcp%3Alaunch%3A1")
        XCTAssertEqual(T3Agents.desktopURL(for: URL(string: "https://github.com/a/b")!).absoluteString, "https://github.com/a/b")
    }
}
