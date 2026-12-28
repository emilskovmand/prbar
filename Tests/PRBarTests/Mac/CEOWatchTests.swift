import XCTest
@testable import PRBar
@testable import PRBarCore

final class CEOWatchTests: XCTestCase {
    private func t3(_ id: String, _ state: AgentState) -> Agent { makeAgent("t3:\(id)", kind: .t3, state: state) }

    func testCollectsAgentsThatStop() {
        var watch = CEOWatch()
        let start = Date()
        watch.update([t3("a", .working), t3("b", .watching), t3("c", .idle), t3("d", .needsYou)], now: start)
        XCTAssertTrue(watch.stopped.isEmpty, "what was already so stays quiet")
        XCTAssertNil(watch.since)

        watch.update([t3("a", .needsYou), t3("b", .watching), t3("c", .idle), t3("d", .needsYou)], now: start + 10)
        watch.update([t3("a", .needsYou), t3("b", .idle), t3("c", .idle), t3("d", .needsYou)], now: start + 20)
        XCTAssertEqual(watch.stopped, ["t3:a": .needsYou, "t3:b": .finished])
        XCTAssertEqual(watch.since, start + 10, "counted from the first one")

        XCTAssertEqual(watch.take().count, 2)
        XCTAssertNil(watch.since)
    }

    func testAgentsThatGoOnOrDisappearDropOut() {
        var watch = CEOWatch()
        watch.update([t3("a", .working), t3("b", .working), t3("c", .working)])
        watch.update([t3("a", .needsYou), t3("b", .idle), t3("c", .idle)])
        watch.update([t3("a", .working), t3("b", .idle)])
        XCTAssertEqual(watch.stopped, ["t3:b": .finished])
        watch.update([t3("a", .working), t3("b", .working)])
        XCTAssertNil(watch.since)
    }

    /// You answered its question; that isn't news.
    func testAnsweringAnAgentStaysQuiet() {
        var watch = CEOWatch()
        watch.update([t3("a", .needsYou)])
        watch.update([t3("a", .idle)])
        XCTAssertTrue(watch.stopped.isEmpty)
    }

    func testOnlyAgentsTheCEOCanReach() {
        var watch = CEOWatch()
        watch.update([makeAgent("cli", state: .working)])
        watch.update([makeAgent("cli", state: .needsYou)])
        XCTAssertTrue(watch.stopped.isEmpty)
    }

    func testAgentsGivenBackAreLeftOutIfTheyWentOn() {
        var watch = CEOWatch()
        watch.update([t3("a", .working), t3("b", .working)])
        watch.update([t3("a", .idle), t3("b", .idle)])
        let taken = watch.take()
        watch.update([t3("a", .working), t3("b", .idle)])
        watch.putBack(taken)
        XCTAssertEqual(watch.stopped, ["t3:b": .finished])
    }
}
