import XCTest
@testable import PRBarCore

/// Reads a made-up `~/.claude` whose session is a live process working in a real git worktree.
final class LocalAgentsTests: XCTestCase {
    private func write(_ json: [String: Any]..., to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let lines = try json.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) + "\n" }
        try lines.joined().write(to: url, atomically: true, encoding: .utf8)
    }

    /// The path the way Claude Code writes it, with backslashes on Windows.
    private func native(_ url: URL) -> String {
        #if os(Windows)
        url.path.replacingOccurrences(of: "/", with: "\\")
        #else
        url.path
        #endif
    }

    func testReadsALiveSessionInAWorktree() throws {
        let dir = try TemporaryDirectory()
        let main = dir.url.appendingPathComponent("shop")
        let worktree = dir.url.appendingPathComponent("bli-1234-sync")
        let file = worktree.appendingPathComponent("a.txt")
        try FileManager.default.createDirectory(at: main, withIntermediateDirectories: true)
        func git(_ args: String...) throws {
            _ = try Shell.run(["git", "-c", "user.name=you", "-c", "user.email=you@example.com",
                               "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"] + args, cwd: main.path)
        }
        try git("init", "-q", "-b", "main")
        try "one\n".write(to: main.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try git("add", ".")
        try git("commit", "-q", "-m", "Start")
        try git("worktree", "add", "-q", "-b", "me/sync", worktree.path)
        try "two\n".write(to: file, atomically: true, encoding: .utf8)

        let claude = dir.url.appendingPathComponent("claude")
        let pid = Int(ProcessInfo.processInfo.processIdentifier)
        try write(["pid": pid, "sessionId": "live", "cwd": native(worktree), "status": "busy", "entrypoint": "cli"],
                  to: claude.appendingPathComponent("sessions/\(pid).json"))
        try write(["pid": 999_999, "sessionId": "dead", "cwd": native(main), "status": "busy"],
                  to: claude.appendingPathComponent("sessions/999999.json"))
        try write(["type": "ai-title", "aiTitle": "Fix the sync job"],
                  ["type": "assistant", "cwd": native(worktree), "timestamp": "2026-12-28T10:00:00.000Z", "message": ["content": [
                      ["type": "tool_use", "name": "Edit", "input": ["file_path": native(file)]],
                  ]]],
                  to: claude.appendingPathComponent("projects/p/live.jsonl"))

        let agents = LocalAgents(claudeDir: claude).poll()
        XCTAssertEqual(agents.map(\.id), ["live"], "the other session's process is gone")
        let agent = try XCTUnwrap(agents.first)
        XCTAssertEqual(agent.name, "Fix the sync job")
        XCTAssertEqual(agent.state, .working)
        XCTAssertEqual(agent.worktree, "bli-1234-sync")
        XCTAssertEqual(agent.branches, ["me/sync"])
        XCTAssertEqual(agent.ticket, "bli-1234")
        XCTAssertTrue(agent.hasCodeChanges)
    }
}
