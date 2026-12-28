import XCTest
@testable import PRBar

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

    /// The CEO is a Claude Code session on this Mac too, but it has its own chat in the window.
    func testTheCEOIsNotListedAsAnAgent() {
        let store = Store(defaults: nil)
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
