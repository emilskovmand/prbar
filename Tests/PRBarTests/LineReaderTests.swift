import XCTest
@testable import PRBarCore

final class LineReaderTests: XCTestCase {
    private func append(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func strings(_ read: LineReader.Read?) -> [String] {
        (read?.lines ?? []).map { String(decoding: $0, as: UTF8.self) }
    }

    func testReadsOnlyCompleteAppendedLines() throws {
        let dir = try TemporaryDirectory()
        let url = dir.url.appendingPathComponent("t.jsonl")
        try "one\ntwo\nthr".write(to: url, atomically: true, encoding: .utf8)
        var reader = LineReader(url: url)
        XCTAssertEqual(strings(reader.read()), ["one", "two"])
        XCTAssertEqual(strings(reader.read()), [])
        try append("ee\nfour\n", to: url)
        XCTAssertEqual(strings(reader.read()), ["three", "four"])
    }

    func testStartsOverWhenTheFileIsRewritten() throws {
        let dir = try TemporaryDirectory()
        let url = dir.url.appendingPathComponent("t.jsonl")
        try "a long first line\n".write(to: url, atomically: true, encoding: .utf8)
        var reader = LineReader(url: url)
        _ = reader.read()
        try "new\n".write(to: url, atomically: true, encoding: .utf8)
        let read = reader.read()
        XCTAssertEqual(read?.restarted, true)
        XCTAssertEqual(strings(read), ["new"])
    }

    func testReadsInBoundedPiecesAndSkipsALineLongerThanTheLimit() throws {
        let dir = try TemporaryDirectory()
        let url = dir.url.appendingPathComponent("t.jsonl")
        try ("ab\n" + String(repeating: "x", count: 25) + "\ncd\nef\n").write(to: url, atomically: true, encoding: .utf8)
        var reader = LineReader(url: url)
        var lines: [String] = []
        var reads = 0
        while let read = reader.read(limit: 10) {
            lines += strings(read)
            reads += 1
            if !read.more { break }
        }
        XCTAssertEqual(lines, ["ab", "cd", "ef"])
        XCTAssertGreaterThan(reads, 3)
        var missing = LineReader(url: dir.url.appendingPathComponent("missing"))
        XCTAssertNil(missing.read())
    }
}
