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

    /// 0.1.59 was installed 8 seconds before the CEO would have heard that an agent had finished.
    func testAnAgentThatStoppedIsNotForgottenWhenPRBarRestarts() throws {
        let start = Date()
        var watch = CEOWatch()
        watch.update([t3("mcp:launch:0bc", .working), t3("b", .working), t3("c", .working)], now: start)
        watch.update([t3("mcp:launch:0bc", .idle), t3("b", .working), t3("c", .working)], now: start + 1)

        var after = try JSONDecoder().decode(CEOWatch.self, from: JSONEncoder().encode(watch))
        after.resume(now: start + 52)
        after.update([], now: start + 53)
        after.update([t3("mcp:launch:0bc", .idle), t3("b", .needsYou), t3("c", .working)], now: start + 55)
        XCTAssertEqual(after.stopped, ["t3:mcp:launch:0bc": .finished, "t3:b": .needsYou], "also what stopped while it was away")
        XCTAssertEqual(try XCTUnwrap(after.since).timeIntervalSince(start), 1, accuracy: 0.01, "and the wait isn't started over")
    }

    func testRestartingWhileTheCEOIsBeingAsked() throws {
        var watch = CEOWatch()
        watch.update([t3("a", .working)])
        watch.update([t3("a", .idle)])
        _ = watch.take()
        var after = watch
        after.resume()
        XCTAssertEqual(after.stopped, ["t3:a": .finished])
        watch.asked()
        after = watch
        after.resume()
        XCTAssertTrue(after.stopped.isEmpty, "it was told, so not again")
    }

    func testABusyDatabaseDoesNotLoseAgents() {
        var watch = CEOWatch()
        watch.update([t3("a", .working), t3("b", .working)])
        watch.update([t3("a", .idle), t3("b", .working)])
        watch.update([])
        watch.update([t3("a", .idle), t3("b", .idle)])
        XCTAssertEqual(watch.stopped, ["t3:a": .finished, "t3:b": .finished])
    }

    func testALaterStopDoesNotRestartTheWait() {
        var watch = CEOWatch()
        let start = Date()
        watch.update([t3("a", .working), t3("b", .working)], now: start)
        watch.update([t3("a", .idle), t3("b", .working)], now: start + 1)
        watch.update([t3("a", .idle), t3("b", .idle)], now: start + 50)
        XCTAssertEqual(watch.since, start + 1)
    }
}
