import Foundation
import PRBarCore

/// The chat with the CEO, who runs your other agents for you.
final class CEO: ObservableObject {
    struct Entry: Codable, Identifiable, Equatable {
        enum Content: Codable, Equatable { case you(String), reply(String), action(Action), failure(String) }

        var id = UUID().uuidString
        var content: Content
    }

    /// Something the CEO did to an agent.
    struct Action: Codable, Equatable {
        enum Kind: String, Codable { case sent, started, stopped, answered }

        let kind: Kind
        let target: String
        var failed = false

        var label: String { kind.rawValue.capitalized }
    }

    /// What's kept between launches.
    struct Chat: Codable, Equatable {
        var session = UUID().uuidString.lowercased()
        /// Claude Code has the session, so the next message resumes it.
        var begun = false
        var entries: [Entry] = []
        /// The agents it started, by id.
        var started: Set<String> = []
    }

    enum Connection { case unknown, needed, unreachable, connecting, ready }

    @Published var draft = ""
    @Published private(set) var chat: Chat
    /// Messages written while the CEO works; they're its next turn.
    @Published private(set) var queued: [String] = []
    @Published private(set) var working = false
    /// Working, and the answer isn't complete yet.
    @Published private(set) var thinking = false
    @Published private(set) var connection = Connection.unknown
    @Published private(set) var error: String?

    private static let entryLimit = 400
    private let file: URL?
    private let work = T3Work()
    private let queue = DispatchQueue(label: "prbar.ceo")
    private var turn: CEOSession?
    /// The entry each tool call added, until its result is in.
    private var calls: [String: (entry: String, kind: Action.Kind)] = [:]
    /// The login that waits for your answer in the browser.
    private var approval: Process?
    /// Counts the logins, so one that was given up can't answer for the next.
    private var approvals = 0
    /// The message of the turn that's running, to send again when T3 Code wasn't connected.
    private var current = ""

    /// Without a `file`, the chat isn't kept.
    init(file: URL? = ceoFolder.appendingPathComponent("chat.json"), chat: Chat? = nil) {
        self.file = file
        let saved = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Chat.self, from: $0) }
        self.chat = chat ?? saved ?? Chat()
    }

    // MARK: Chat

    var canSend: Bool {
        connection != .connecting && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Sends the draft, or keeps it for the next turn while the CEO works.
    func send() {
        guard canSend else { return }
        queued.append(draft)
        draft = ""
        error = nil
        // Connecting sends it.
        if !working, connection != .needed { startTurn() }
    }

    /// Stops what the CEO is doing. What it already told the agents stands.
    func stop() { turn?.stop() }

    func startOver() {
        guard !working else { return }
        chat = Chat()
        error = nil
        save()
    }

    private func startTurn() {
        guard !queued.isEmpty else { return }
        current = queued.joined(separator: "\n\n")
        queued = []
        chat.entries.append(Entry(content: .you(current)))
        working = true
        thinking = true
        do {
            try Self.writeInstructions(to: ceoFolder)
            turn = try CEOSession(message: current, session: chat.session, resuming: chat.begun,
                                  onEvent: { [weak self] in self?.handle($0) }, onEnd: { [weak self] in self?.ended($0) })
        } catch {
            ended(Self.describe(error))
        }
    }

    func handle(_ event: CEOSession.Event) {
        switch event {
        case .tools(let status):
            if status == "needs-auth" {
                // It can't do anything without T3's tools, so don't let it answer.
                connection = .needed
                turn?.stop()
            } else {
                connection = .ready
                if status == "failed" { error = "The CEO can't reach your agents. Is T3 Code running?" }
            }
        case .reply(let text):
            guard connection != .needed else { return }
            chat.begun = true
            add(.reply(text))
        case .toolCall(let id, let name, let input):
            chat.begun = true
            guard let kind = Self.actionKind(tool: name, action: input.action) else { return }
            let entry = add(.action(Action(kind: kind, target: input.title ?? "an agent")))
            calls[id] = (entry, kind)
            if input.title == nil, let thread = input.threadId { nameTarget(of: entry, thread: thread) }
        case .toolResult(let id, let failed, let text):
            guard let call = calls.removeValue(forKey: id) else { return }
            if failed {
                update(call.entry) { $0.failed = true }
            } else if call.kind == .started, let thread = Self.threadID(in: text) {
                chat.started.insert("t3:\(thread)")
            }
        case .failure(let message):
            add(.failure(message))
        case .model(let model):
            // A dated name such as "claude-opus-5-6-20261201" is the same model.
            if !model.hasPrefix(CEOSession.model) { error = "This answer came from \(model) instead of \(CEOSession.model)" }
        case .finished:
            thinking = false
        }
    }

    private func ended(_ problem: String?) {
        working = false
        thinking = false
        turn = nil
        calls = [:]
        // Cut off before it answered, Claude Code may or may not have kept the session, and its id can't be used twice.
        if !chat.begun { chat.session = UUID().uuidString.lowercased() }
        if connection == .needed {
            // Not sent after all; connecting sends it.
            if case .you? = chat.entries.last?.content { chat.entries.removeLast() }
            queued.insert(current, at: 0)
        } else if let problem {
            error = problem
        }
        save()
        if connection != .needed, problem == nil { startTurn() }
    }

    @discardableResult private func add(_ content: Entry.Content) -> String {
        let entry = Entry(content: content)
        chat.entries.append(entry)
        if chat.entries.count > Self.entryLimit { chat.entries.removeFirst(chat.entries.count - Self.entryLimit) }
        return entry.id
    }

    private func update(_ id: String, _ change: (inout Action) -> Void) {
        guard let i = chat.entries.lastIndex(where: { $0.id == id }), case .action(var action) = chat.entries[i].content else { return }
        change(&action)
        chat.entries[i].content = .action(action)
    }

    private func nameTarget(of entry: String, thread: String) {
        queue.async { [weak self, work] in
            guard let title = try? work.title(of: thread) else { return }
            DispatchQueue.main.async {
                self?.update(entry) { $0 = Action(kind: $0.kind, target: title, failed: $0.failed) }
                self?.save()
            }
        }
    }

    private func save() {
        guard let file, let data = try? JSONEncoder().encode(chat) else { return }
        do { try data.write(to: file, options: .atomic) } catch { NSLog("PRBar: couldn't save the CEO chat: \(error)") }
    }

    // MARK: T3 Code

    /// Finds out whether the CEO is connected, so the window can offer it before you write anything.
    func checkConnection() {
        guard !working, connection == .unknown || connection == .unreachable else { return }
        queue.async { [weak self] in
            let result = Result { try T3Connection.check() }
            DispatchQueue.main.async {
                guard let self, !self.working, self.connection == .unknown || self.connection == .unreachable else { return }
                switch result {
                case .success(.approved): self.connected()
                case .success(.needed): self.connection = .needed
                case .success(.unreachable): self.connection = .unreachable
                case .failure(let failure): self.error = Self.describe(failure)
                }
            }
        }
    }

    /// Opens T3 Code's approval page, to let the CEO in or to give it other access than it has.
    func connect() {
        guard connection != .connecting, !working else { return }
        connection = .connecting
        error = nil
        approvals += 1
        let number = approvals
        queue.async { [weak self] in
            let started = Result {
                try T3Connection.askForApproval { [weak self] approved in
                    guard let self, number == self.approvals else { return }
                    self.approval = nil
                    if approved { return self.connected() }
                    self.notApproved()
                    self.error = "T3 Code didn't approve the CEO"
                }
            }
            DispatchQueue.main.async {
                guard let self, number == self.approvals else {
                    // Cancelled before the page opened.
                    if case .success(let process) = started { process.terminate() }
                    return
                }
                switch started {
                case .success(let process):
                    if self.connection == .connecting { self.approval = process }
                case .failure(let failure):
                    self.notApproved()
                    self.error = Self.describe(failure)
                }
            }
        }
    }

    func cancelConnecting() {
        guard connection == .connecting else { return }
        approvals += 1
        approval?.terminate()
        approval = nil
        notApproved()
    }

    /// Asking for a new approval drops the one it had, so look at what's left.
    private func notApproved() {
        connection = .unknown
        checkConnection()
    }

    /// For when the page was closed.
    func openApprovalAgain() {
        guard connection == .connecting else { return }
        approval?.terminate()
        approval = nil
        connection = .unknown
        connect()
    }

    private func connected() {
        connection = .ready
        error = nil
        if !working { startTurn() }
    }

    static func actionKind(tool: String, action: String?) -> Action.Kind? {
        switch tool.components(separatedBy: "__").last {
        case "t3_thread_send": return .sent
        case "t3_thread_launch": return .started
        case "t3_thread_interrupt": return .stopped
        case "t3_pending_request" where action == "respond": return .answered
        default: return nil
        }
    }

    /// The new thread's id in what `t3_thread_launch` answered.
    static func threadID(in result: String) -> String? {
        struct Launched: Decodable { let threadId: String }
        return (try? JSONDecoder().decode(Launched.self, from: Data(result.utf8)))?.threadId
    }

    private static func describe(_ error: Error) -> String {
        (error as? Shell.Failure)?.description ?? error.localizedDescription
    }

    // MARK: Instructions

    static let instructionsName = "CLAUDE.md"

    /// Yours to edit, so a file that's already there is left as it is.
    static func writeInstructions(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(instructionsName)
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        try Data(instructions.utf8).write(to: file)
    }

    static let instructions = """
        # You are the CEO

        You run the user's other agents. The user talks only to you, in PRBar's Agents window, and you talk to the agents: the threads in T3 Code on this Mac. Next to this chat the user sees each agent's latest screenshot. You are not a T3 Code thread yourself.

        ## How you work

        - Act when the user writes to you. Don't keep watching the agents after you have answered.
        - Look before you answer or act: list the threads of all projects, and read the ones the message is about.
        - Do it with T3 Code's tools: `t3_thread_list`, `t3_thread_read`, `t3_thread_send`, `t3_thread_interrupt`, `t3_thread_launch`, `t3_pending_request` and `t3_project_list`. The user's request to you is their request to use these.
        - Pass on what the user decided in full. The agent hasn't seen this chat, so include the reason and any limits the user gave.
        - Start a new thread only for work the user asked for that no thread is already on. Start it in the project it belongs to, in its own worktree when it will change files.
        - Stop a thread only when the user asks for that, or for something that can't happen while it runs.

        ## What stays with the user

        - When an agent asks a question, tell the user what it asks and what the options are. Answer the agent only with what the user has decided.
        - You can't approve permission requests. Say which thread is waiting, so the user can open it.
        - Agents that run outside T3 Code (a terminal, Claude Desktop, Codex) can't be reached with these tools. Say so when one is meant.

        ## How you write

        - The chat is narrow: a few short sentences, or a short list. No tables or headings.
        - Call threads by their title.
        - PRBar lists every message you send and every thread you start or stop, so say what it means rather than repeating it.
        - If something didn't work, say so.

        """
}
