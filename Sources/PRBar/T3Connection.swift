import Foundation
import PRBarCore

/// The CEO's way into T3 Code: its thread tools, which T3 Code opens to an outside app once you approve
/// it on a page in your browser. Each provider signs in and keeps the approval itself.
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

    /// Asks the provider whether T3 Code lets the CEO in.
    static func check(_ provider: CEOProvider) throws -> Status {
        guard provider.isInstalled else { throw Shell.Failure(description: provider.notInstalled) }
        try FileManager.default.createDirectory(at: ceoFolder, withIntermediateDirectories: true)
        switch provider {
        case .claude:
            try addServer()
            return status(in: try describeServer() ?? "")
        case .codex:
            guard isRunning() else { return .unreachable }
            let list = try Shell.run(["codex", "mcp", "list", "--json", "-c", codexURL()], cwd: ceoFolder.path, timeout: 60)
            return codexStatus(in: list)
        }
    }

    static func codexStatus(in list: Data) -> Status {
        struct Server: Decodable {
            let name: String
            let auth_status: String?
        }
        let status = (try? JSONDecoder().decode([Server].self, from: list))?.first { $0.name == server }?.auth_status
        return status == nil || status == "not_logged_in" ? .needed : .approved
    }

    private static func codexURL() throws -> String { try CEOProvider.codexServer(url)[0] }

    /// Whether T3 Code's server answers at all; without a key it says no, which is an answer.
    private static func isRunning() -> Bool {
        (try? Shell.run(["curl", "-s", "-o", "/dev/null", "--max-time", "5", url], timeout: 10)) != nil
    }

    /// Opens T3 Code's approval page and waits for your answer there. `onEnd` is called on the main thread
    /// with whether you approved; terminating the process gives up waiting.
    static func askForApproval(for provider: CEOProvider, onEnd: @escaping (Bool) -> Void) throws -> Process {
        guard provider.isInstalled else { throw Shell.Failure(description: provider.notInstalled) }
        try FileManager.default.createDirectory(at: ceoFolder, withIntermediateDirectories: true)
        let login: [String]
        switch provider {
        case .claude:
            try addServer()
            login = ["claude", "mcp", "login", server]
        case .codex:
            login = ["codex", "mcp", "login", server, "-c", try codexURL()]
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        // The login only runs in a terminal, so `script` gives it one.
        process.arguments = ["script", "-q", "/dev/null"] + login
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
        String(decoding: try Shell.run(["claude", "mcp"] + args, cwd: ceoFolder.path, timeout: 60), as: UTF8.self)
    }
}
