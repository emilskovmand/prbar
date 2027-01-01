import XCTest
@testable import PRBar
@testable import PRBarCore

final class FoldedRunTests: XCTestCase {
    private func message(_ id: String, _ outcomes: [CEONews.Outcome?], titles: [String]? = nil) -> CEO.Entry {
        let parts = outcomes.enumerated().map { i, outcome in
            CEONews.Part(text: "text", about: [.init(agent: "t3:\(i)", title: titles?[i] ?? "Agent \(i)", since: Date(), outcome: outcome)])
        }
        return CEO.Entry(id: id, content: .reply("text"), unprompted: true, news: CEONews(parts: parts))
    }

    private func ids(_ rows: [ChatRow]) -> [[String]] {
        rows.map { row in
            switch row {
            case .entry(let entry): [entry.id]
            case .handled(let run): ["handled"] + run.map(\.id)
            }
        }
    }

    func testHandledMessagesGoTogetherAndOpenOnesStay() {
        let entries = [message("a", [.answered]), message("b", [.merged]), message("open", [nil]), message("half", [.answered, nil]),
                       message("c", [.handled]), CEO.Entry(id: "you", content: .you("Hi")), message("d", [.approved])]
        XCTAssertEqual(ids(ChatRow.rows(of: entries)), [["handled", "a", "b"], ["open"], ["half"], ["handled", "c"], ["you"], ["handled", "d"]])
        XCTAssertEqual(ChatRow.run(with: "b", in: entries), "a")
        XCTAssertNil(ChatRow.run(with: "open", in: entries))
    }

    func testALineNamesTheAgentsAndHowItEnded() {
        let two = message("a", [.answered, .merged], titles: ["Fix sync", "Export"]).news!
        XCTAssertEqual(ChatRow.title(of: two), "Fix sync and 1 more")
        XCTAssertEqual(ChatRow.outcome(of: two), "Handled")
        let same = message("b", [.merged, .merged], titles: ["Fix sync", "Fix sync"]).news!
        XCTAssertEqual(ChatRow.title(of: same), "Fix sync")
        XCTAssertEqual(ChatRow.outcome(of: same), "Merged")
    }

    func testAWorkingCardShowsTheFirstWords() {
        XCTAssertEqual(WorkCard.opening(of: "## Plan\n\nFirst the lock."), "Plan")
        XCTAssertEqual(WorkCard.opening(of: "---\n- Reading the diff\n- Then the tests"), "Reading the diff")
        XCTAssertNil(WorkCard.opening(of: "\n"))
        XCTAssertNil(WorkCard.opening(of: nil))
    }

    /// An agent's first picture doesn't move its card while your mouse is over them.
    func testACardKeepsItsPlaceWhenItGetsAPicture() {
        let groups = AgentsView.Groups(["a", "b"].map { Store.LinkedAgent(agent: makeAgent($0, state: .working), pr: nil) })
        let first = Arrangement(groups, held: nil, kept: [], last: Arrangement(), pictured: ["a"])
        XCTAssertEqual(first.pictured, ["a"])
        XCTAssertEqual(Arrangement(groups, held: first, kept: [], last: first, pictured: ["a", "b"]).pictured, ["a"])
        XCTAssertEqual(Arrangement(groups, held: nil, kept: [], last: first, pictured: ["a", "b"]).pictured, ["a", "b"])
    }
}
