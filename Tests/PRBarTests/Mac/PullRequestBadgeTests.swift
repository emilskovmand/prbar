import XCTest
@testable import PRBar
@testable import PRBarCore

final class PullRequestBadgeTests: XCTestCase {
    private func names(_ prs: [PullRequest], lookUp: ((_ keys: [String]) throws -> [PullRequestNames.Named])? = nil) -> PullRequestNames {
        let names = PullRequestNames(lookUp: lookUp)
        names.update(prs)
        return names
    }

    /// The badges in a message, as they read.
    private func badges(_ text: String, _ names: PullRequestNames) -> [String] {
        Markdown.segments(text, threads: Threads(), names: names).flatMap { segment -> [String] in
            let texts: [NSAttributedString] = switch segment {
            case .text(let text), .quote(let text): [text]
            case .table(let table): table.rows.flatMap { $0 }
            case .code, .image: []
            }
            return texts.flatMap { text -> [String] in
                var found: [String] = []
                text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
                    if let cell = (value as? NSTextAttachment)?.attachmentCell as? PullRequestBadgeCell { found.append(cell.label) }
                }
                return found
            }
        }
    }

    private func pr(_ number: Int, _ title: String = "Fix the sync job") -> PullRequest {
        PullRequest(repo: "Acme/shop", number: number, title: title, url: URL(string: "https://github.com/acme/shop/pull/\(number)")!, isDraft: false, headRef: "b",
                    reviewDecision: nil, mergeable: "MERGEABLE", unresolvedThreads: 0, checksPassed: 1, checksFailed: 0, checksPending: 0)
    }

    func testSaysWhatAPullRequestChangesTheFirstTimeAMessageNamesIt() {
        let names = names([pr(418)])
        XCTAssertEqual(badges("**The fix (#418)** is ready.\n\n- Merge #418 or acme/shop#418, see [#418](https://github.com/acme/shop/pull/418).", names),
                       ["#418 Fix the sync job", "#418", "#418", "#418"])
    }

    func testLeavesOtherNumbersAlone() {
        let names = names([pr(418), pr(7)])
        XCTAssertEqual(badges("Answer #7, #418px, a#418, `#418`, #419 and [the review](https://github.com/acme/shop/pull/418#issuecomment-1)", names), [])
        XCTAssertEqual(badges("```\n#418\n```", names), [])
    }

    func testCopyingGivesTheNumber() {
        guard case .text(let text)? = Markdown.segments("Merge #418?", threads: Threads(), names: names([pr(418)])).first else { return XCTFail() }
        XCTAssertEqual(Badges.plain(text), "Merge #418?")
    }

    func testTitlesWithoutTheirLabels() {
        XCTAssertEqual(PullRequestNames.title("[staging] ABC-12 | keep the month"), "Keep the month")
        XCTAssertEqual(PullRequestNames.title("fix(ui): the header"), "The header")
        XCTAssertEqual(PullRequestNames.title("ABC-12: Safer admin"), "Safer admin")
        XCTAssertEqual(PullRequestNames.title("Sync | Fix it"), "Sync | Fix it")
        XCTAssertEqual(PullRequestNames.title("[WIP]"), "[WIP]")
    }

    func testLooksUpTheOnesItDoesNotKnow() {
        var asked: [[String]] = []
        let names = names([pr(418)]) { keys in
            asked.append(keys)
            return [.init(repo: "acme/shop", number: 400, title: "Older one", url: URL(string: "https://github.com/acme/shop/pull/400")!, state: .merged)]
        }
        XCTAssertEqual(badges("#400, #12 and #5000", names), [], "not known yet")
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(asked, [["Acme/shop#400"]], "spelled as GitHub does; numbers far from the newest are left alone")
        XCTAssertEqual(badges("#400, #12 and #5000", names), ["#400 Older one"])
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(asked.count, 1)
    }

    func testReadsGitHubsAnswer() throws {
        let json = #"{"data":{"a0":{"number":4,"title":"fix: it","url":"https://github.com/a/b/pull/4","state":"OPEN","isDraft":true,"repository":{"nameWithOwner":"a/b"}},"a1":null,"a2":{}}}"#
        XCTAssertEqual(try PullRequestNames.named(in: Data(json.utf8)), [.init(repo: "a/b", number: 4, title: "It", url: URL(string: "https://github.com/a/b/pull/4")!, state: .draft)])
    }
}
