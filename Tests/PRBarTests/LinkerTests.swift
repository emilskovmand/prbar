import XCTest
@testable import PRBarCore

final class LinkerTests: XCTestCase {
    func testLinkedPRWinsAndRepoCaseDoesNotMatter() {
        let prs = [makePR(12, repo: "acme/shop"), makePR(12, repo: "acme/api"), makePR(13, branch: "feature")]
        let agent = makeAgent(prRepo: "Acme/API", prNumber: 12, branches: ["feature"])
        XCTAssertEqual(Linker.match(agent, in: prs)?.repo, "acme/api")
    }

    func testANumberWithoutRepoMustBeUnique() {
        let prs = [makePR(12, repo: "acme/shop"), makePR(12, repo: "acme/api")]
        XCTAssertNil(Linker.match(makeAgent(prNumber: 12), in: prs))
        XCTAssertEqual(Linker.match(makeAgent(prNumber: 12), in: [prs[0]])?.repo, "acme/shop")
    }

    func testFallsBackToTheBranchWhenTheLinkedPRIsNotYours() {
        let prs = [makePR(7, branch: "bli-1-fix")]
        let agent = makeAgent(prRepo: "other/repo", prNumber: 99, branches: ["bli-1-fix"])
        XCTAssertEqual(Linker.match(agent, in: prs)?.number, 7)
    }

    func testTicketLinksOnlyOneCandidate() {
        let prs = [makePR(1, branch: "bli-1637-api"), makePR(2, branch: "bli-1637-ui"), makePR(3, branch: "bli-200-x")]
        XCTAssertEqual(Linker.match(makeAgent(ticket: "bli-200"), in: prs)?.number, 3)
        // A stack on one ticket: only the worktree tells which PR it is.
        XCTAssertNil(Linker.match(makeAgent(ticket: "bli-1637"), in: prs))
        XCTAssertEqual(Linker.match(makeAgent(ticket: "bli-1637", worktree: "bli-1637-ui"), in: prs)?.number, 2)
        XCTAssertNil(Linker.match(makeAgent(ticket: "bli-999"), in: prs))
    }

    func testTicketIDs() {
        XCTAssertEqual(ticketID(in: "feature/BLI-1637-fix"), "bli-1637")
        XCTAssertEqual(ticketID(in: "wip_bli-42_more"), "bli-42")
        XCTAssertEqual(ticketID(in: "Fix UTF-16 decoding for BLI-77"), "bli-77")
        XCTAssertNil(ticketID(in: "Handle utf-8 and sha-256 and iso-8601"))
        XCTAssertNil(ticketID(in: "abc-1"))      // one digit isn't a ticket
        XCTAssertNil(ticketID(in: "xbli-1234567"))
    }
}
