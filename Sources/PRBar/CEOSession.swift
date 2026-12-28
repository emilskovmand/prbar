import Foundation
import PRBarCore

/// Runs the CEO as Claude Code sessions of PRBar's own, one process per turn, so it isn't a thread in
/// T3 Code. It has no tools but T3's thread tools, which it reaches the way any outside app does: after
/// you approve it once in T3 Code.
final class CEOSession {
    enum Event: Equatable {
        /// Whether T3's tools answered: "connected", "needs-auth", "failed"…
        case tools(status: String)
        case reply(String)
        case toolCall(id: String, name: String, input: ToolInput)
        case toolResult(id: String, failed: Bool, text: String)
        case failure(String)
        /// The model that wrote an answer.
        case model(String)
        /// The answer is complete; the process takes a moment longer to quit.
        case finished
    }

    enum Kind {
        /// A turn of the chat with you.
        case chat(session: String, resuming: Bool)
        /// A look at agents that stopped, to decide whether to write to you. It's a session of its own, so it
        /// doesn't fill up the chat, and it can only read.
        case look
    }

    static let model = "claude-opus-5-6"
    private static let readingTools = ["t3_thread_list", "t3_thread_read", "t3_project_list"]
    private static let actingTools = [
        "t3_thread_send", "t3_thread_launch", "t3_thread_interrupt", "t3_pending_request", "t3_thread_configure",
        "t3_thread_organize", "t3_thread_update", "create_threads", "delegate_task", "task_cancel", "schedule_task",
    ]

    struct ToolInput: Decodable, Equatable {
        var threadId: String?
        var title: String?
        var action: String?
    }

    private let process = Process()

    /// Starts a turn. `onEvent` and `onEnd` are called on the main thread; `onEnd` gets what went wrong, if anything.
    init(_ kind: Kind, message: String, images: [URL] = [], instructions: String, onEvent: @escaping (Event) -> Void, onEnd: @escaping (String?) -> Void) throws {
        let config = ["mcpServers": [T3Connection.server: ["type": "http", "url": T3Connection.url]]]
        var args = [
            "claude", "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--model", Self.model,
            "--append-system-prompt", instructions, "--system-prompt-snapshot", "off", "--tools", "",
            "--strict-mcp-config", "--mcp-config", String(decoding: try JSONEncoder().encode(config), as: UTF8.self),
        ]
        switch kind {
        case .chat(let session, let resuming):
            args += ["--allowedTools", "mcp__\(T3Connection.server)", resuming ? "--resume" : "--session-id", session]
        case .look:
            args += ["--allowedTools"] + Self.readingTools.map { "mcp__\(T3Connection.server)__\($0)" }
            args += ["--disallowedTools"] + Self.actingTools.map { "mcp__\(T3Connection.server)__\($0)" }
            args += ["--no-session-persistence"]
        }
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = args
        process.currentDirectoryURL = ceoFolder
        process.environment = Self.environment

        // From a file rather than a pipe, which would kill PRBar with SIGPIPE if claude quits without reading it.
        let input = FileManager.default.temporaryDirectory.appendingPathComponent("prbar-ceo-\(UUID().uuidString)")
        let content = images.compactMap(CEOImages.block) + [["type": "text", "text": message]]
        try JSONSerialization.data(withJSONObject: ["type": "user", "message": ["role": "user", "content": content]]).write(to: input)
        defer { try? FileManager.default.removeItem(at: input) }
        let out = Pipe(), err = Pipe()
        process.standardInput = try FileHandle(forReadingFrom: input)
        process.standardOutput = out
        process.standardError = err
        try process.run()

        let process = process
        DispatchQueue.global(qos: .userInitiated).async {
            var errors = Data()
            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global(qos: .utility).async { errors = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }

            var buffer = Data()
            while case let chunk = out.fileHandleForReading.availableData, !chunk.isEmpty {
                buffer.append(chunk)
                while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                    let events = Self.events(in: buffer[..<newline])
                    buffer = Data(buffer[(newline + 1)...])
                    if !events.isEmpty { DispatchQueue.main.async { events.forEach(onEvent) } }
                }
            }
            process.waitUntilExit()
            group.wait()
            let problem = Self.problem(status: process.terminationStatus, killed: process.terminationReason == .uncaughtSignal,
                                       errors: String(decoding: errors, as: UTF8.self))
            DispatchQueue.main.async { onEnd(problem) }
        }
    }

    func stop() { process.terminate() }

    // MARK: Reading

    /// The events in one line of claude's stream.
    static func events(in line: Data) -> [Event] {
        guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return [] }
        switch message["type"] as? String {
        case "system":
            guard message["subtype"] as? String == "init" else { return [] }
            let servers = message["mcp_servers"] as? [[String: Any]] ?? []
            let status = servers.first { $0["name"] as? String == T3Connection.server }?["status"] as? String
            return [.tools(status: status ?? "failed")]
        case "assistant", "user":
            let body = message["message"] as? [String: Any]
            let events = (body?["content"] as? [[String: Any]] ?? []).compactMap(event)
            // Claude Code writes some messages itself, such as errors, as "<synthetic>".
            guard let model = body?["model"] as? String, model.hasPrefix("claude") else { return events }
            return [.model(model)] + events
        case "result":
            guard message["is_error"] as? Bool == true else { return [.finished] }
            return [.failure(message["result"] as? String ?? "The CEO couldn't finish"), .finished]
        default:
            return []
        }
    }

    private static func event(_ block: [String: Any]) -> Event? {
        switch block["type"] as? String {
        case "text":
            guard let text = block["text"] as? String, !text.isEmpty else { return nil }
            return .reply(text)
        case "tool_use":
            guard let id = block["id"] as? String, let name = block["name"] as? String else { return nil }
            let input = (block["input"]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
                .flatMap { try? JSONDecoder().decode(ToolInput.self, from: $0) }
            return .toolCall(id: id, name: name, input: input ?? ToolInput())
        case "tool_result":
            guard let id = block["tool_use_id"] as? String else { return nil }
            let parts = (block["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }
            return .toolResult(id: id, failed: block["is_error"] as? Bool ?? false,
                               text: parts?.joined(separator: "\n") ?? block["content"] as? String ?? "")
        default:
            return nil
        }
    }

    private static func problem(status: Int32, killed: Bool, errors: String) -> String? {
        if killed || status == 0 || status == 143 { return nil }  // finished, or you stopped it
        // `env` answers 127 when there is no such command.
        if status == 127 { return "The CEO needs Claude Code, and the claude command wasn't found" }
        let line = errors.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n").first ?? ""
        return line.isEmpty ? "Claude Code quit with exit code \(status)" : line
    }

    private static var environment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = Shell.path
        return environment
    }
}
