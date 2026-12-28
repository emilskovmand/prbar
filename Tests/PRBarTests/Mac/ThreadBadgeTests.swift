import XCTest
@testable import PRBar

final class ThreadBadgeTests: XCTestCase {
    private func threads(_ titles: [String: String]) -> Threads {
        let threads = Threads()
        threads.update(titles.map { id, title in
            makeAgent("t3:\(id)", name: title, kind: .t3, state: .working)
        })
        return threads
    }

    /// The badges in a message, as "id:copied text".
    private func badges(_ text: String, _ threads: Threads) -> [String] {
        Markdown.segments(text, threads: threads).flatMap { segment -> [NSAttributedString] in
            switch segment {
            case .text(let text), .quote(let text): [text]
            case .table(let table): table.rows.flatMap { $0 }
            case .code, .image: []
            }
        }.flatMap { text -> [String] in
            var found: [String] = []
            text.enumerateAttribute(.threadBadge, in: NSRange(location: 0, length: text.length)) { id, range, _ in
                if let id { found.append("\(id):\(Badges.plain(text.attributedSubstring(from: range)))") }
            }
            return found
        }
    }

    func testFindsTheThreadInEveryKindOfLink() throws {
        for link in ["thread:mcp:launch:0bc", "https://app.t3.codes/threads/env-1/mcp%3Alaunch%3A0bc", "t3-thread://v2/env-1/mcp%3Alaunch%3A0bc", "t3code://threads/env-1/mcp%3Alaunch%3A0bc"] {
            XCTAssertEqual(Threads.threadID(in: try XCTUnwrap(URL(string: link))), "mcp:launch:0bc", link)
        }
        XCTAssertNil(Threads.threadID(in: URL(string: "https://github.com/a/threads/b")!))
        XCTAssertNil(Threads.threadID(in: URL(string: "https://app.t3.codes/settings")!))
    }

    func testBadgesEverywhereInAMessage() {
        let threads = threads(["a": "Fix the sync job"])
        XCTAssertEqual(badges("## [Fix the sync job](thread:a)\nIt's done\n- see [Old one](thread:gone)\n\n| T |\n|---|\n| **[Fix the sync job](thread:a)** |", threads),
                       ["a:Fix the sync job", "gone:Old one", "a:Fix the sync job"])
    }

    func testBoldTitlesInOlderMessages() {
        let threads = threads(["a": "Fix the sync job", "b": "Checkout", "c": "Same title here", "d": "Same title here"])
        XCTAssertEqual(badges("**Fix the sync job** is done, **fix the sync job now**, fix the sync job", threads), ["a:Fix the sync job"])
        XCTAssertEqual(badges("**Checkout** works, **Same title here**", threads), [], "an ordinary word, and one that fits two threads")
    }

    func testCopyingGivesThePlainTitle() throws {
        guard case .text(let text)? = Markdown.segments("Can [Fix the sync job](thread:a) merge?\nYes.", threads: threads(["a": "Fix the sync job"])).first else { return XCTFail() }
        XCTAssertEqual(Badges.plain(text), "Can Fix the sync job merge?\nYes.")
        XCTAssertEqual(Threads.withoutLinks("Can [Fix it](thread:a) and [x](https://x.y)?"), "Can Fix it and [x](https://x.y)?")
    }

    func testKnowsWhichThreadsATextNames() {
        let text = "Can [Fix the sync job](https://app.t3.codes/threads/env/mcp%3Aa) go in before [Other](thread:b)?"
        XCTAssertTrue(Threads.links(text, to: "mcp:a"))
        XCTAssertTrue(Threads.links(text, to: "b"))
        XCTAssertFalse(Threads.links(text, to: "a"))
    }
}
