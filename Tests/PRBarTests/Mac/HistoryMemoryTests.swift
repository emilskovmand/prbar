import XCTest
@testable import PRBarCore

final class HistoryMemoryTests: XCTestCase {
    func testFreesEachPieceOfATranscriptBeforeTheNext() throws {
        let dir = try TemporaryDirectory()
        let url = dir.url.appendingPathComponent("long.jsonl")
        let line = #"{"type":"user","cwd":"/tmp/app","text":""# + String(repeating: "x", count: 1 << 20) + "\"}\n"
        try Data(String(repeating: line, count: 128).utf8).write(to: url)

        // The outer pool stands in for the poll: what isn't freed along the way is still there at its end.
        let grown = autoreleasepool {
            let before = footprint()
            var summary = SessionHistory.Summary(url: url)
            SessionHistory.update(&summary)
            XCTAssertEqual(summary.cwd, "/tmp/app")
            return footprint() - before
        }
        XCTAssertLessThan(grown, 64 << 20, "reading 128 MB left \(grown >> 20) MB in memory")
    }

    /// The memory this process uses, as Activity Monitor counts it.
    private func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        XCTAssertEqual(status, KERN_SUCCESS)
        return Int(info.phys_footprint)
    }
}
