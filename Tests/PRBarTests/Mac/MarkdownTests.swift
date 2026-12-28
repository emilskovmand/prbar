import XCTest
@testable import PRBar

final class MarkdownTests: XCTestCase {
    private func texts(_ markdown: String) -> [String] {
        Markdown.segments(markdown).map { segment in
            switch segment {
            case .text(let text): return text.string.replacingOccurrences(of: "\u{2028}", with: "⏎")
            case .quote(let text): return "quote:" + text.string
            case .code(let code): return "code:" + code
            case .table(let table): return "table:" + table.rows.map { $0.map(\.string).joined(separator: "|") }.joined(separator: "/")
            case .image(let file): return "image:" + file.path
            }
        }
    }

    func testBlocks() {
        XCTAssertEqual(texts("# Title\nOne\ntwo\n\nThree"), ["Title\nOne⏎two\nThree"])
        XCTAssertEqual(texts("- a\n- b\n  1. c\n- [x] done\n- [ ] open"), ["\t•\ta\n\t•\tb\n\t1.\tc\n\t☑\tdone\n\t☐\topen"])
        XCTAssertEqual(texts("Run:\n```sh\nls  -la\n\n  x\n```\nDone"), ["Run:", "code:ls  -la\n\n  x", "Done"])
        XCTAssertEqual(texts("a\n\n> b\n>\n> - c\n\nd"), ["a", "quote:b\n\t•\tc", "d"])
        XCTAssertEqual(texts("> q\n\n---\n\nx"), ["quote:q", "\u{00A0}\nx"], "a divider isn't part of the quote")
        XCTAssertEqual(texts("plain"), ["plain"])
        XCTAssertEqual(texts(""), [])
    }

    func testTables() throws {
        guard case .table(let table)? = Markdown.segments("| A | B | C |\n|:--|:-:|--:|\n| **x** | | `1` |\n| y | z |").first else { return XCTFail("no table") }
        XCTAssertEqual(table.alignments, [.left, .center, .right])
        XCTAssertEqual(table.rows.map { $0.map(\.string) }, [["A", "B", "C"], ["x", "", "1"], ["y", "z", ""]])
        let least = Markdown.leastWidth(table)
        XCTAssertGreaterThan(least, 60)
        XCTAssertEqual(Markdown.columnWidths(table, in: 500).reduce(0, +), 500, accuracy: 1, "fills the width")
        XCTAssertEqual(Markdown.columnWidths(table, in: 10).reduce(0, +), least - 1, accuracy: 1, "and scrolls when that's too little")
    }

    /// While the agent is still writing it.
    func testUnfinishedMarkdownStaysReadable() {
        XCTAssertEqual(texts("Before\n\n| Name | Val"), ["Before\n| Name | Val"])
        XCTAssertEqual(texts("Look:\n```\nlet x"), ["Look:", "code:let x"])
        XCTAssertEqual(texts("**bold not clo"), ["**bold not clo"])
    }

    func testOnlyImagesOnThisMacAreShown() throws {
        let dir = try TemporaryDirectory()
        let file = dir.url.appendingPathComponent("shot.png")
        try Data([1]).write(to: file)
        XCTAssertEqual(texts("See\n\n![shot](\(file.path))\n\nok"), ["See", "image:\(file.path)", "ok"])
        XCTAssertEqual(texts("![logo](https://example.com/x.png)"), ["logo"])
    }
}
