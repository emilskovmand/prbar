import XCTest
@testable import PRBar
@testable import PRBarCore

final class BoardTests: XCTestCase {
    private func groups(_ states: [(String, AgentState)]) -> AgentsView.Groups {
        .init(states.map { .init(agent: makeAgent("t3:\($0.0)", kind: .t3, state: $0.1), pr: nil) })
    }

    private func linked(_ id: String, _ state: AgentState = .idle) -> Store.LinkedAgent { .init(agent: makeAgent("t3:\(id)", kind: .t3, state: state), pr: nil) }

    func testCardsStayPutWhileTheMouseIsOverThem() {
        let before = Arrangement(groups([("a", .working), ("b", .working), ("c", .idle)]))
        let after = groups([("a", .idle), ("b", .working), ("c", .idle), ("d", .working), ("e", .needsYou)])
        let held = Arrangement(after, held: before, kept: [], last: before)
        XCTAssertEqual(held.working, ["t3:a", "t3:b", "t3:d"], "a is idle now, but keeps its place, and a new one goes to the end")
        XCTAssertEqual(held.idle, ["t3:c"])
        XCTAssertEqual(held.needsYou, ["t3:e"])
        let free = Arrangement(after, held: nil, kept: [], last: held)
        XCTAssertEqual(free.working, ["t3:b", "t3:d"])
        XCTAssertEqual(Set(free.idle), ["t3:a", "t3:c"])
    }

    func testASettledCardKeepsItsPlaceUntilItGoes() {
        let before = Arrangement(groups([("a", .idle), ("b", .idle), ("c", .idle)]))
        let after = groups([("a", .idle), ("c", .idle)])
        XCTAssertEqual(Arrangement(after, held: nil, kept: ["t3:b"], last: before).idle, before.idle)
        XCTAssertEqual(Arrangement(after, held: nil, kept: [], last: before).idle.count, 2)
    }

    // MARK: Settling

    private final class T3 {
        var calls: [(thread: String, settles: Bool, done: (String?) -> Void)] = []
    }

    private func settler(_ t3: T3, undoTime: TimeInterval = 0.05) -> Settler {
        let settler = Settler(undoTime: undoTime)
        settler.ask = { t3.calls.append(($0, $1, $2)) }
        return settler
    }

    private func wait(_ time: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(time)) }

    func testSettlesAndLeavesAfterAWhile() {
        let t3 = T3(), settler = settler(t3)
        settler.settle(linked("a"), .init())
        settler.settle(linked("a"), .init())
        XCTAssertEqual(t3.calls.map(\.thread), ["a"], "a second click doesn't ask again")
        XCTAssertEqual(settler.entries["t3:a"]?.state, .settling)
        t3.calls[0].done(nil)
        XCTAssertEqual(settler.entries["t3:a"]?.state, .settled)
        wait(0.15)
        XCTAssertNil(settler.entries["t3:a"])
    }

    func testASettledCardWaitsForTheMouseToLeave() {
        let t3 = T3(), settler = settler(t3)
        settler.isHeld = true
        settler.settle(linked("a"), .init())
        t3.calls[0].done(nil)
        wait(0.15)
        XCTAssertEqual(settler.entries["t3:a"]?.state, .settled)
        settler.isHeld = false
        XCTAssertNil(settler.entries["t3:a"])
    }

    func testUndoAlsoWhileT3CodeIsStillAtIt() {
        let t3 = T3(), settler = settler(t3, undoTime: 5)
        settler.settle(linked("a"), .init())
        settler.undo("t3:a")
        XCTAssertEqual(t3.calls.count, 1, "one after the other")
        t3.calls[0].done(nil)
        XCTAssertEqual(t3.calls.map(\.settles), [true, false])
        XCTAssertEqual(settler.entries["t3:a"]?.state, .undoing)
    }

    func testSaysWhyT3CodeRefused() {
        let t3 = T3(), settler = settler(t3)
        settler.settle(linked("a", .working), .init())
        t3.calls[0].done(Settler.reason(#"{"_tag":"OrchestratorMcpFailure","message":"Thread a is still running. Stop it before settling."}"#))
        XCTAssertEqual(settler.entries["t3:a"]?.state, .refused("It's still running. Stop it first."))
        settler.settle(linked("a"), .init())
        XCTAssertEqual(t3.calls.count, 2, "it can be tried again")
        XCTAssertEqual(Settler.reason(#"Error: {"message":"No such thread"}"#), "T3 Code didn't do it: No such thread")
    }

    func testOnlyThreadsOfT3CodeCanBeSettled() {
        XCTAssertTrue(Settler.canSettle(makeAgent("t3:a", kind: .t3)))
        XCTAssertFalse(Settler.canSettle(makeAgent("b", kind: .local)))
    }
}
