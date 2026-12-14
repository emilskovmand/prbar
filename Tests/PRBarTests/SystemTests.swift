import XCTest
@testable import PRBar

final class SystemTests: XCTestCase {
    func testProcessFactsComeFromTheKernel() {
        XCTAssertEqual(Processes.parent(of: getpid()), getppid())
        XCTAssertNotNil(Processes.path(of: getpid()))
        XCTAssertNil(Processes.parent(of: 999_999))
        let name = ProcessInfo.processInfo.processName
        XCTAssertTrue(Processes.anyNamed(containing: String(name.prefix(6)).uppercased()))
        XCTAssertFalse(Processes.anyNamed(containing: "no-such-process-\(UUID().uuidString.prefix(8))"))
    }

    func testShellReportsFailuresAndDoesNotDeadlockOnLargeErrorOutput() throws {
        // Over 64 KB on stderr fills the pipe unless it's read while the command runs.
        let out = try Shell.run(["sh", "-c", "head -c 300000 /dev/zero >&2; echo done"], timeout: 10)
        XCTAssertEqual(String(decoding: out, as: UTF8.self), "done\n")

        XCTAssertThrowsError(try Shell.run(["sh", "-c", "echo nope >&2; exit 3"])) { error in
            XCTAssertEqual((error as? Shell.Failure)?.status, 3)
            XCTAssertEqual("\(error)", "nope")
        }
        XCTAssertThrowsError(try Shell.run(["no-such-command-prbar"])) { error in
            XCTAssertEqual((error as? Shell.Failure)?.status, 127)
        }
        let start = Date()
        XCTAssertThrowsError(try Shell.run(["sleep", "5"], timeout: 0.3))
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }
}
