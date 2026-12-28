import XCTest
@testable import PRBarCore

final class SystemTests: XCTestCase {
    func testProcessFactsComeFromTheKernel() {
        let pid = ProcessInfo.processInfo.processIdentifier
        #if os(Windows)
        XCTAssertNotNil(Processes.parent(of: pid))
        #else
        XCTAssertEqual(Processes.parent(of: pid), getppid())
        #endif
        XCTAssertNotNil(Processes.path(of: pid))
        XCTAssertTrue(Processes.isAlive(pid))
        XCTAssertFalse(Processes.isAlive(999_999))
        XCTAssertNil(Processes.parent(of: 999_999))
        let name = ProcessInfo.processInfo.processName
        XCTAssertTrue(Processes.anyNamed(containing: String(name.prefix(6)).uppercased()))
        XCTAssertFalse(Processes.anyNamed(containing: "no-such-process-\(UUID().uuidString.prefix(8))"))
    }

    #if os(Linux)
    func testReadsProcStat() {
        // A process can name itself anything, including something that looks like the fields after it.
        let fields = Processes.statFields("4242 (co) S 1 (dex) R 17 4242 4242 34818 4242 0")
        XCTAssertEqual(fields?.prefix(5), ["R", "17", "4242", "4242", "34818"])
        XCTAssertNil(Processes.statFields(""))
    }

    func testNamesTerminalDevices() {
        XCTAssertEqual(Processes.ttyName(device: 0x8802), "/dev/pts/2")
        XCTAssertEqual(Processes.ttyName(device: 0x10_8801), "/dev/pts/257")
        XCTAssertEqual(Processes.ttyName(device: 0x0401), "/dev/tty1")
        XCTAssertNil(Processes.ttyName(device: 0), "no terminal")
    }
    #endif

    /// A shell script on macOS and Linux, and its PowerShell counterpart on Windows.
    private func script(_ sh: String, windows: String) -> [String] {
        #if os(Windows)
        ["powershell", "-NoProfile", "-Command", windows]
        #else
        ["sh", "-c", sh]
        #endif
    }

    func testShellReportsFailuresAndDoesNotDeadlockOnLargeErrorOutput() throws {
        // Over 64 KB on stderr fills the pipe unless it's read while the command runs.
        let out = try Shell.run(script("head -c 300000 /dev/zero >&2; echo done",
                                             windows: "[Console]::Error.Write('x' * 300000); 'done'"), timeout: 30)
        XCTAssertEqual(String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), "done")

        XCTAssertThrowsError(try Shell.run(script("echo nope >&2; exit 3",
                                                         windows: "[Console]::Error.WriteLine('nope'); exit 3"))) { error in
            XCTAssertEqual((error as? Shell.Failure)?.status, 3)
            XCTAssertEqual("\(error)", "nope")
        }
        XCTAssertThrowsError(try Shell.run(["no-such-command-prbar"])) { error in
            XCTAssertEqual((error as? Shell.Failure)?.status, 127)
        }
        let start = Date()
        XCTAssertThrowsError(try Shell.run(script("exec sleep 5", windows: "Start-Sleep 5"), timeout: 0.3))
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    func testProjectNameOfAWorktreeIsTheMainCheckouts() throws {
        let dir = try TemporaryDirectory()
        let worktree = dir.url.appendingPathComponent("worktrees/fix-1/Sources")
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        try Data("gitdir: /Users/me/development/shop/.git/worktrees/fix-1\n".utf8)
            .write(to: dir.url.appendingPathComponent("worktrees/fix-1/.git"))
        XCTAssertEqual(projectName(of: worktree.path), "shop")
        let main = dir.url.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: main.appendingPathComponent(".git"), withIntermediateDirectories: true)
        XCTAssertEqual(projectName(of: main.path), "app")
    }
}
