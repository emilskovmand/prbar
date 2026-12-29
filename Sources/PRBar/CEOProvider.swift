import Foundation
import PRBarCore

/// What the CEO runs on: a command line agent you have installed, one process per turn. It gets no tools
/// but T3 Code's thread tools.
enum CEOProvider: String, Codable, CaseIterable, Identifiable {
    case claude, codex

    struct Model: Equatable, Identifiable {
        let id: String
        let name: String
    }

    var id: String { rawValue }

    var name: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        }
    }

    var command: String { rawValue }

    var defaultModel: Model {
        switch self {
        case .claude: return Model(id: "claude-opus-5-6", name: "Claude Opus 5.6")
        case .codex: return Model(id: "gpt-6.3-astra", name: "GPT-6.3 Astra")
        }
    }

    /// The models to choose from. Codex keeps a list of the ones your account has; Claude Code doesn't.
    var models: [Model] {
        switch self {
        case .claude:
            return [
                defaultModel, Model(id: "claude-fable-5-2", name: "Claude Fable 5.2"), Model(id: "claude-opus-5-5", name: "Claude Opus 5.5"),
                Model(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5"), Model(id: "claude-haiku-5-5", name: "Claude Haiku 5.5"),
            ]
        case .codex:
            let home = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.codex"
            let listed = (try? Data(contentsOf: URL(fileURLWithPath: home + "/models_cache.json"))).map(Self.codexModels) ?? []
            return listed.contains(defaultModel) ? listed : [defaultModel] + listed
        }
    }

    static func codexModels(in cache: Data) -> [Model] {
        struct Cache: Decodable {
            struct Entry: Decodable {
                let slug: String
                let display_name: String?
                let visibility: String?
                let priority: Int?
            }
            let models: [Entry]
        }
        let entries = (try? JSONDecoder().decode(Cache.self, from: cache))?.models ?? []
        return entries.filter { $0.visibility == "list" }.sorted { ($0.priority ?? .max) < ($1.priority ?? .max) }.map { entry in
            // The default keeps its own name, however the list spells it.
            entry.slug == CEOProvider.codex.defaultModel.id ? CEOProvider.codex.defaultModel : Model(id: entry.slug, name: entry.display_name ?? entry.slug)
        }
    }

    var isInstalled: Bool { Self.isInstalled(command, path: Shell.path) }

    static func isInstalled(_ command: String, path: String) -> Bool {
        path.split(separator: ":").contains { FileManager.default.isExecutableFile(atPath: "\($0)/\(command)") }
    }

    // MARK: Turns

    enum Turn {
        /// A turn of the chat with you, in the provider's session.
        case chat(session: String, resuming: Bool)
        /// A look at agents that stopped, to decide whether to write to you. It's a session of its own, so it
        /// doesn't fill up the chat, and it can only read.
        case look
        /// Passes on an answer with this one tool. It needs nothing of the chat, so it runs next to it. The
        /// provider runs the command `check` before the call, and doesn't make it unless that succeeds.
        case passOn(tool: String, check: String)
        /// Only writes; it has no tools at all.
        case write
    }

    private static let readingTools = ["t3_thread_list", "t3_thread_read", "t3_project_list"]
    private static let actingTools = [
        "t3_thread_send", "t3_thread_launch", "t3_thread_interrupt", "t3_pending_request", "t3_thread_configure",
        "t3_thread_organize", "t3_thread_update", "create_threads", "delegate_task", "task_cancel", "schedule_task",
    ]

    /// The command for a turn. What it reads from its input is `input(message:images:)`.
    func arguments(_ turn: Turn, model: String, instructions: String, images: [URL], server: String = T3Connection.url) throws -> [String] {
        switch self {
        case .claude:
            let prefix = "mcp__\(T3Connection.server)"
            let config = ["mcpServers": [T3Connection.server: ["type": "http", "url": server]]]
            let args = [
                "claude", "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--model", model,
                "--append-system-prompt", instructions, "--system-prompt-snapshot", "off", "--tools", "",
                "--strict-mcp-config",
            ]
            let tools = ["--mcp-config", String(decoding: try JSONEncoder().encode(config), as: UTF8.self)]
            switch turn {
            case .chat(let session, let resuming):
                return args + tools + ["--allowedTools", prefix, resuming ? "--resume" : "--session-id", session]
            case .look:
                return args + tools + ["--allowedTools"] + Self.readingTools.map { "\(prefix)__\($0)" }
                    + ["--disallowedTools"] + Self.actingTools.map { "\(prefix)__\($0)" } + ["--no-session-persistence"]
            case .passOn(let tool, let check):
                let hooks = ["hooks": ["PreToolUse": [["matcher": ".*", "hooks": [["type": "command", "command": check]]] as [String: Any]]]]
                let settings = try JSONSerialization.data(withJSONObject: hooks, options: [.sortedKeys, .withoutEscapingSlashes])
                return args + tools + ["--effort", "low", "--settings", String(decoding: settings, as: UTF8.self), "--allowedTools", "\(prefix)__\(tool)"]
                    + ["--disallowedTools"] + Self.actingTools.filter { $0 != tool }.map { "\(prefix)__\($0)" } + ["--no-session-persistence"]
            case .write:
                return args + ["--effort", "low", "--no-session-persistence"]
            }
        case .codex:
            var args = ["codex", "exec"]
            var tail = ["-"]
            var settings = [
                // Your own Codex settings can hold other tools and models, which aren't the CEO's.
                "sandbox_mode=\"read-only\"", "approval_policy=\"never\"", "web_search=\"disabled\"",
                "features.shell_tool=false", "features.apps=false", "features.plugins=false", "features.multi_agent=false",
                "features.image_generation=false", "features.browser_use=false", "features.computer_use=false", "features.in_app_browser=false",
                "developer_instructions=\(try Self.toml(instructions))",
            ]
            if case .write = turn {} else { settings += try Self.codexServer(server) }
            var once: [String] = []
            switch turn {
            case .chat(let session, let resuming):
                if resuming {
                    args.append("resume")
                    tail = [session, "-"]
                }
            case .look:
                once = ["--ephemeral"]
                settings.append("mcp_servers.\(T3Connection.server).enabled_tools=[\(Self.readingTools.map { "\"\($0)\"" }.joined(separator: ","))]")
            case .passOn(let tool, let check):
                // The check is PRBar's own, so it needs no approval from you.
                once = ["--ephemeral", "--dangerously-bypass-hook-trust"]
                settings += ["mcp_servers.\(T3Connection.server).enabled_tools=[\"\(tool)\"]", "model_reasoning_effort=\"low\"",
                             "hooks.PreToolUse=[{matcher=\".*\",hooks=[{type=\"command\",command=\(try Self.toml(check))}]}]"]
            case .write:
                once = ["--ephemeral"]
                settings.append("model_reasoning_effort=\"low\"")
            }
            return args + images.flatMap { ["--image", $0.path] } + once
                + ["--json", "--skip-git-repo-check", "--ignore-user-config", "--ignore-rules", "-m", model]
                + settings.flatMap { ["-c", $0] } + tail
        }
    }

    /// T3 Code's tools for Codex. It doesn't start without them, since the CEO could only guess then.
    static func codexServer(_ url: String) throws -> [String] {
        let server = "mcp_servers.\(T3Connection.server)"
        return ["\(server).url=\(try toml(url))", "\(server).required=true", "\(server).default_tools_approval_mode=\"approve\""]
    }

    /// A string as TOML writes it, which is how JSON does, but for `\/`.
    private static func toml(_ text: String) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: try encoder.encode(text), as: UTF8.self)
    }

    func input(message: String, images: [URL]) throws -> Data {
        switch self {
        case .claude:
            let content = images.compactMap(CEOImages.block) + [["type": "text", "text": message]]
            return try JSONSerialization.data(withJSONObject: ["type": "user", "message": ["role": "user", "content": content]])
        case .codex:
            return Data(message.utf8)
        }
    }

    // MARK: Reading

    /// The events in one line of the provider's output.
    func events(in line: Data) -> [CEOSession.Event] {
        guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return [] }
        switch self {
        case .claude: return Self.claudeEvents(message)
        case .codex: return Self.codexEvents(message)
        }
    }

    private static func claudeEvents(_ message: [String: Any]) -> [CEOSession.Event] {
        switch message["type"] as? String {
        case "system":
            guard message["subtype"] as? String == "init" else { return [] }
            let servers = message["mcp_servers"] as? [[String: Any]] ?? []
            let status = servers.first { $0["name"] as? String == T3Connection.server }?["status"] as? String
            return [.tools(status: status ?? "failed")]
        case "assistant", "user":
            let body = message["message"] as? [String: Any]
            let events = (body?["content"] as? [[String: Any]] ?? []).compactMap(claudeEvent)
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

    private static func claudeEvent(_ block: [String: Any]) -> CEOSession.Event? {
        switch block["type"] as? String {
        case "text":
            guard let text = block["text"] as? String, !text.isEmpty else { return nil }
            return .reply(text)
        case "tool_use":
            guard let id = block["id"] as? String, let name = block["name"] as? String else { return nil }
            return .toolCall(id: id, name: name, input: toolInput(block["input"]))
        case "tool_result":
            guard let id = block["tool_use_id"] as? String else { return nil }
            return .toolResult(id: id, failed: block["is_error"] as? Bool ?? false, text: text(of: block["content"]))
        default:
            return nil
        }
    }

    private static func codexEvents(_ message: [String: Any]) -> [CEOSession.Event] {
        let item = message["item"] as? [String: Any] ?? [:]
        let id = item["id"] as? String ?? ""
        switch (message["type"] as? String, item["type"] as? String) {
        case ("thread.started", _):
            // It only starts when T3's tools answered.
            return (message["thread_id"] as? String).map { [.session($0), .tools(status: "connected")] } ?? []
        case ("item.started", "mcp_tool_call"):
            return [.toolCall(id: id, name: item["tool"] as? String ?? "", input: toolInput(item["arguments"]))]
        case ("item.completed", "mcp_tool_call"):
            let result = item["result"] as? [String: Any]
            let failed = item["status"] as? String == "failed" || item["error"] as? [String: Any] != nil || result?["is_error"] as? Bool == true
            return [.toolResult(id: id, failed: failed, text: text(of: result?["content"]))]
        case ("item.completed", "agent_message"):
            // "I'll check your threads", while it works; the chat already shows that it's thinking.
            guard item["phase"] as? String != "commentary", let text = item["text"] as? String, !text.isEmpty else { return [] }
            return [.reply(text)]
        case ("turn.completed", _):
            return [.finished]
        case ("turn.failed", _):
            let error = message["error"] as? [String: Any]
            return [.failure(error?["message"] as? String ?? "The CEO couldn't finish"), .finished]
        default:
            return []
        }
    }

    private static func toolInput(_ value: Any?) -> CEOSession.ToolInput {
        value.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
            .flatMap { try? JSONDecoder().decode(CEOSession.ToolInput.self, from: $0) } ?? CEOSession.ToolInput()
    }

    private static func text(of content: Any?) -> String {
        (content as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? content as? String ?? ""
    }

    // MARK: Problems

    /// Why a turn didn't work, from what the command left behind.
    func problem(status: Int32, killed: Bool, errors: String) -> CEOSession.Problem? {
        if killed || status == 0 || status == 143 { return nil }  // finished, or you stopped it
        // `env` answers 127 when there is no such command.
        if status == 127 { return .other(notInstalled) }
        if self == .codex, errors.contains("required MCP servers failed") {
            return errors.contains("authentication required") || errors.contains("AuthRequired") ? .needsApproval : .unreachable
        }
        let lines = errors.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // Codex logs before it says what's wrong.
        let line = (self == .codex ? lines.last { $0.hasPrefix("Error: ") }?.dropFirst("Error: ".count).description : nil) ?? lines.first
        return .other("\(name): \(line ?? "quit with exit code \(status)")")
    }

    var notInstalled: String {
        "The CEO runs on \(name), and the \(command) command wasn't found. Install it, or choose another under Runs On in the ••• menu."
    }
}
