import AppKit
import XCTest
@testable import PRBar
@testable import PRBarCore

final class PanelTests: XCTestCase {
    func testArrowKeysMoveAndStopAtTheEnds() {
        let ids = ["a", "b", "c"]
        XCTAssertEqual(PanelNavigator.move(from: nil, by: 1, in: ids), "a")
        XCTAssertEqual(PanelNavigator.move(from: nil, by: -1, in: ids), "c")
        XCTAssertEqual(PanelNavigator.move(from: "a", by: 1, in: ids), "b")
        XCTAssertEqual(PanelNavigator.move(from: "c", by: 1, in: ids), "c")
        XCTAssertEqual(PanelNavigator.move(from: "a", by: -1, in: ids), "a")
        XCTAssertEqual(PanelNavigator.move(from: "gone", by: 1, in: ids), "a")
        XCTAssertNil(PanelNavigator.move(from: "a", by: 1, in: []))
    }

    func testKeys() {
        func command(_ code: UInt16, _ chars: String? = nil, _ mods: NSEvent.ModifierFlags = []) -> PanelNavigator.Command? {
            PanelNavigator.command(keyCode: code, characters: chars, modifiers: mods)
        }
        XCTAssertEqual(command(18, "1", .command), .tab(.mine))
        XCTAssertEqual(command(19, "2", [.command, .numericPad]), .tab(.review))
        XCTAssertEqual(command(20, "3", .command), .tab(.diagram))
        XCTAssertEqual(command(126), .move(-1))
        XCTAssertEqual(command(125), .move(1))
        XCTAssertEqual(command(36), .open)
        XCTAssertEqual(command(53), .close)
        XCTAssertNil(command(15, "r", .command), "⌘R stays with the refresh button")
        XCTAssertNil(command(125, nil, .shift))
        XCTAssertNil(command(18, "1"))
    }

    func testDestinationOfAChatT3Runs() {
        let url = URL(string: "t3code://threads/e/t")!
        XCTAssertEqual(ChatOpener.destination(for: makeAgent().hostedByT3(at: url)), "Opens in T3 Code")
    }

    func testMostActionableTagsComeFirst() {
        let pr = makePR(1, review: "CHANGES_REQUESTED", mergeable: "CONFLICTING", threads: 2, failed: 1, pending: 3)
        let row = Store.Row(pr: pr, agents: [makeAgent(state: .needsYou)], latestChat: nil)
        XCTAssertEqual(prTags(row).map(\.text),
                       ["Agent needs you", "1 failing", "Conflicts", "Changes requested", "2 unresolved", "3 running"])
    }

    func testAQuietPRSaysWhatItWaitsFor() {
        let ready = Store.Row(pr: makePR(1, review: "APPROVED"), agents: [makeAgent(state: .working)], latestChat: nil)
        XCTAssertEqual(prTags(ready).map(\.text), ["Agent working", "Ready to merge"])
        let waiting = Store.Row(pr: makePR(2, review: "REVIEW_REQUIRED"), agents: [], latestChat: nil)
        XCTAssertEqual(prTags(waiting).map(\.text), ["Awaiting review"])
        let approvedButFailing = Store.Row(pr: makePR(3, review: "APPROVED", failed: 2), agents: [], latestChat: nil)
        XCTAssertEqual(prTags(approvedButFailing).map(\.text), ["2 failing", "Approved"])
    }

    func testDiagramGroups() {
        let now = Date()
        let agents = [
            makeAgent("busy", state: .working, lastActivity: now),
            makeAgent("recent", lastActivity: now.addingTimeInterval(-60)),
            makeAgent("old", lastActivity: now.addingTimeInterval(-3600)),
        ].map { Store.LinkedAgent(agent: $0, pr: nil) }
        let (trees, idle) = DiagramView.groups(agents, now: now)
        XCTAssertEqual(trees.map(\.id), ["busy"])
        XCTAssertEqual(idle.map(\.id), ["recent"])
    }
}
