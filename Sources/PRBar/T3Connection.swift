import Foundation
import PRBarCore

/// The CEO's way into T3 Code: its thread tools, which T3 Code opens to an outside app once you approve
/// it on a page in your browser. Claude Code keeps the approval, for the CEO's folder only.
enum T3Connection {
    enum Status: Equatable { case approved, needed, unreachable }

    static let server = "t3-code"

    /// Where T3 Code's server listens, which it writes down when it starts.
    static var url: String {
        struct Runtime: Decodable { let origin: String }
        let file = T3Agents.defaultStateDirectory.appendingPathComponent("server-runtime.json")
        let runtime = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Runtime.self, from: $0) }
        return (runtime?.origin ?? "http://127.0.0.1:3773") + "/mcp"
    }

    /// Asks Claude Code whether T3 Code lets the CEO in.
    static func check() throws -> Status {
        try addServer()
        return status(in: try describeServer() ?? "")
    }

    /// Opens T3 Code's approval page and waits for your answer there. `onEnd` is called on the main thread
    /// with whether you approved; terminating the process gives up waiting.
    static func askForApproval(onEnd: @escaping (Bool) -> Void) throws -> Process {
        try addServer()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        // The login only runs in a terminal, so `script` gives it one.
        process.arguments = ["script", "-q", "/dev/null", "claude", "mcp", "login", server]
        process.currentDirectoryURL = ceoFolder
        process.environment = ProcessInfo.processInfo.environment.merging(["PATH": Shell.path]) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in
            let approved = process.terminationReason == .exit && process.terminationStatus == 0
            DispatchQueue.main.async { onEnd(approved) }
        }
        try process.run()
        return process
    }

    /// What `claude mcp get` says about the server.
    static func status(in description: String) -> Status {
        let line = description.split(separator: "\n").first { $0.contains("Status:") } ?? ""
        if line.contains("Failed") { return .unreachable }
        return line.contains("Connected") ? .approved : .needed
    }

    /// Adds T3 Code's server for the CEO's folder, again when T3 Code has moved to another port.
    private static func addServer() throws {
        try FileManager.default.createDirectory(at: ceoFolder, withIntermediateDirectories: true)
        if let known = try describeServer() {
            if known.contains(url) { return }
            _ = try claude("remove", "--scope", "local", server)
        }
        _ = try claude("add", "--scope", "local", "--transport", "http", server, url)
    }

    /// Nil when Claude Code doesn't know the server.
    private static func describeServer() throws -> String? {
        do {
            return try claude("get", server)
        } catch let failure as Shell.Failure where failure.status == 1 {
            return nil
        }
    }

    private static func claude(_ args: String...) throws -> String {
        do {
            return String(decoding: try Shell.run(["claude", "mcp"] + args, cwd: ceoFolder.path, timeout: 60), as: UTF8.self)
        } catch let failure as Shell.Failure where failure.status == 127 {
            throw Shell.Failure(description: "The CEO needs Claude Code, and the claude command wasn't found")
        }
    }
}
