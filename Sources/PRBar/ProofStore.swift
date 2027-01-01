import CryptoKit
import Foundation
import PRBarCore

/// The before and after of each thread's work. Agents put them in a folder on this Mac, where PRBar checks
/// them, watches whether the code changes afterwards, and removes them some days after the work is over.
final class ProofStore: ObservableObject {
    /// What PRBar knows about a proof, kept next to it.
    struct Notes: Codable, Equatable {
        /// The version of `proof.json` this is about.
        var savedAt: Date
        var code: CodeState?
        var folder: String?
        var repository: String?
        var base: String?
        /// The pull request it went into, when it was made before there was one.
        var pr: String?
        var mergedAt: Date?
        /// How the comparison with the code came out last, and for which commit.
        var freshness: Proof.Freshness?
        var compared: String?
    }

    /// That an agent was asked for a before and after.
    struct Request: Codable, Equatable {
        enum State: String, Codable { case sending, sent, failed }
        var at: Date
        var state: State
        var problem: String?
        /// The CEO asked, which it does once.
        var byCEO: Bool
        /// The CEO asked at some point, also when you asked again since.
        var ceoAsked: Bool?
    }

    /// A pull request of a thread, with its proof or the lack of one. Without a pull request it's work that isn't in one yet.
    struct Slot: Identifiable, Equatable {
        let thread: String
        let pr: T3Work.ThreadPR?
        let proof: Proof?

        var id: String { proof?.id ?? "\(thread) \(pr?.key ?? "")" }
        /// What a request for it is kept under.
        var requestKey: String { pr?.key ?? "thread:\(thread)" }
        var label: String { pr.map { "#\($0.number)" } ?? "Not in a pull request" }
    }

    /// Whether an agent still does something by itself, and when it last did.
    struct Activity: Equatable {
        var isBusy: Bool
        var last: Date?

        init(isBusy: Bool, last: Date?) {
            self.isBusy = isBusy
            self.last = last
        }

        /// One that only waits for a pull request isn't busy, since that can take days.
        init(_ agent: Agent) {
            isBusy = agent.state == .working || agent.runningSubagents > 0 || agent.isWaiting && agent.waits.contains { $0.pr == nil }
            // While it works this changes all the time, and only matters by the hour.
            last = isBusy ? agent.lastActivity.map { Date(timeIntervalSinceReferenceDate: ($0.timeIntervalSinceReferenceDate / 300).rounded(.down) * 300) } : agent.lastActivity
        }
    }

    /// Where it stands with a newer version of a proof that's out of date.
    enum Renewal: Equatable {
        case possible
        /// The agent is still at it, so there's nothing to do yet.
        case busy
        /// It should be at it, but nothing has happened for too long.
        case stuck
        case asking
        case asked(Date, byCEO: Bool)
        /// It was asked, and stopped without a new one.
        case unanswered(Date)
        case failed(String)

        var canAsk: Bool {
            switch self {
            case .possible, .stuck, .unanswered, .failed: true
            case .busy, .asking, .asked: false
            }
        }
    }

    /// After this long without a sign of the agent, you can ask for a newer version anyway.
    static let patience: TimeInterval = 3600
    /// How long a proof stays after its pull request was merged or closed, or its thread when it never had one.
    static let keptAfterwards: TimeInterval = 3 * 86400
    static let defaultFolder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".prbar/proof")
    private static let notesName = "notes.json", checkName = "check.txt", requestsName = "requests.json"

    @Published private(set) var proofs: [Proof] = []
    /// By thread.
    @Published private(set) var pullRequests: [String: [T3Work.ThreadPR]] = [:]
    /// By pull request, or by thread when there's none.
    @Published private(set) var requests: [String: Request] = [:]

    /// By thread.
    @Published private(set) var activities: [String: Activity] = [:]

    let folder: URL?
    private let work: T3Work
    private let queue = DispatchQueue(label: "prbar.proof", qos: .utility)
    private var timer: Timer?
    private var reading = false
    /// Threads that may have a before and after in their last message, with when they were last active.
    private var idle: [String: Date] = [:]
    private var open: Set<String> = []
    /// Your pull requests as GitHub has them, by key in lowercase.
    private var onGitHub: [String: PullRequest] = [:]
    // Only used on `queue`.
    private var searched: [String: Date] = [:]
    private var comparedAt: [String: Date] = [:]
    private var checked: [String: String] = [:]

    /// Sends the agent of a thread a message, and calls back with what went wrong, if anything.
    var send: (_ thread: String, _ message: String, _ done: @escaping (String?) -> Void) -> Void = { _, _, done in done("PRBar isn't connected to T3 Code") }

    /// Without a `folder`, it only holds what it's given.
    init(folder: URL?, work: T3Work = T3Work(), proofs: [Proof] = [], pullRequests: [String: [T3Work.ThreadPR]] = [:]) {
        self.folder = folder
        self.work = work
        self.proofs = proofs
        self.pullRequests = pullRequests
        if let folder, let data = try? Data(contentsOf: folder.appendingPathComponent(Self.requestsName)) {
            requests = (try? JSONDecoder().decode([String: Request].self, from: data)) ?? [:]
            // PRBar quit while it was asking.
            for (key, request) in requests where request.state == .sending {
                requests[key]?.state = .failed
                requests[key]?.problem = "PRBar quit while it was asking."
            }
        }
    }

    /// Explains the form to the agents, and starts looking for what they hand over.
    func start() {
        guard let folder, timer == nil else { return }
        do {
            // The pictures are private, so other accounts on this Mac can't look.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data(ProofGuide.text(folder: folder.path).utf8).write(to: folder.appendingPathComponent("README.md"), options: .atomic)
        } catch { NSLog("PRBar: couldn't set up the folder for before and after: \(error)") }
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    func update(_ agents: [Agent], github: [PullRequest]) {
        let threads = agents.filter { $0.kind == .t3 && $0.id.hasPrefix("t3:") }
        open = Set(threads.map { String($0.id.dropFirst(3)) })
        idle = Dictionary(threads.filter { $0.state != .working }.map { (String($0.id.dropFirst(3)), $0.lastActivity ?? .distantPast) }, uniquingKeysWith: max)
        let activities = Dictionary(threads.map { (String($0.id.dropFirst(3)), Activity($0)) }, uniquingKeysWith: { a, _ in a })
        if activities != self.activities { self.activities = activities }
        onGitHub = Dictionary(github.map { ($0.key.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: What a thread has

    /// What to show for a thread: its open pull requests first. When the agent handed something over, what PRBar found itself doesn't count.
    func slots(of thread: String) -> [Slot] {
        let mine = proofs.filter { $0.thread == thread }
        let handed = mine.filter { !$0.isFound }
        let shown = (handed.isEmpty ? mine : handed).sorted { $0.savedAt > $1.savedAt }
        let prs = pullRequests[thread] ?? []
        var slots = shown.map { proof in Slot(thread: thread, pr: proof.pr.map { key in prs.first { $0.key == key } ?? .init(key: key, url: nil, state: nil, isDraft: false, checks: nil, base: nil, mergedAt: nil) }, proof: proof) }
        for pr in prs where pr.isOpen && !pr.isDraft && !slots.contains(where: { $0.pr?.key == pr.key }) { slots.append(Slot(thread: thread, pr: pr, proof: nil)) }
        // The newest of each pull request; an older one was replaced.
        var seen: Set<String> = []
        slots = slots.filter { $0.pr == nil || seen.insert($0.pr?.key ?? "").inserted }
        func rank(_ slot: Slot) -> Int { slot.pr.map { $0.isOpen ? 1 : 2 } ?? 0 }
        return slots.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    enum Checks: Equatable { case passed, failed, running, unknown }

    func checks(of pr: T3Work.ThreadPR) -> Checks {
        switch onGitHub[pr.key]?.ci {
        case .passing: return .passed
        case .failing: return .failed
        case .pending: return .running
        case .none?, nil: break
        }
        return switch pr.checks {
        case "passing": .passed
        case "failing": .failed
        case "pending": .running
        default: .unknown
        }
    }

    // MARK: Asking for one

    /// Whether the CEO may still ask for this one itself.
    func canCEOAsk(_ slot: Slot) -> Bool { slot.proof == nil && requests[slot.requestKey]?.ceoAsked != true }

    func ask(_ slot: Slot, byCEO: Bool = false, _ done: @escaping (String?) -> Void = { _ in }) {
        let key = slot.requestKey
        guard requests[key]?.state != .sending else { return }
        requests[key] = Request(at: Date(), state: .sending, byCEO: byCEO, ceoAsked: byCEO || requests[key]?.ceoAsked == true)
        saveRequests()
        send(slot.thread, ProofGuide.request(for: slot, folder: folder?.path ?? Self.defaultFolder.path)) { [weak self] problem in
            guard let self else { return }
            self.requests[key]?.state = problem == nil ? .sent : .failed
            // What a tool says can be pages long.
            self.requests[key]?.problem = problem.map { String(($0.components(separatedBy: "\n").first ?? $0).prefix(160)) }
            // It never reached the agent, so it doesn't count as the one time.
            if problem != nil, byCEO { self.requests[key]?.ceoAsked = nil }
            self.saveRequests()
            done(problem)
        }
    }

    func renewal(of slot: Slot, now: Date = Date()) -> Renewal {
        Self.renewal(activities[slot.thread], requests[slot.requestKey], madeAt: slot.proof?.savedAt ?? .distantPast, now: now)
    }

    static func renewal(_ activity: Activity?, _ request: Request?, madeAt: Date, now: Date) -> Renewal {
        let isBusy = activity?.isBusy == true, last = activity?.last ?? .distantPast
        // A newer proof answers the request.
        guard let request, request.at > madeAt else {
            guard isBusy else { return .possible }
            return now.timeIntervalSince(last) > patience ? .stuck : .busy
        }
        switch request.state {
        case .sending: return .asking
        case .failed: return .failed(request.problem ?? "")
        case .sent:
            let hasStopped = !isBusy && last > request.at
            return hasStopped || now.timeIntervalSince(max(last, request.at)) > patience ? .unanswered(request.at) : .asked(request.at, byCEO: request.byCEO)
        }
    }

    private func saveRequests() {
        guard let folder, let data = try? JSONEncoder().encode(requests) else { return }
        do { try data.write(to: folder.appendingPathComponent(Self.requestsName), options: .atomic) } catch { NSLog("PRBar: couldn't save what agents were asked: \(error)") }
    }

    // MARK: Reading

    private func refresh() {
        guard let folder, !reading else { return }
        reading = true
        let (idle, open, github) = (idle, open, onGitHub)
        queue.async { [weak self] in
            guard let self else { return }
            let read = self.read(folder, idle: idle, open: open, github: github, now: Date())
            DispatchQueue.main.async {
                self.reading = false
                if read.proofs != self.proofs { self.proofs = read.proofs }
                // T3's database can be busy for a moment; the last answer stays.
                if let prs = read.pullRequests, prs != self.pullRequests { self.pullRequests = prs }
            }
        }
    }

    /// One look at the folder. Runs on `queue`, or in a test.
    func read(_ folder: URL, idle: [String: Date], open: Set<String>, github: [String: PullRequest], now: Date) -> (proofs: [Proof], pullRequests: [String: [T3Work.ThreadPR]]?) {
        let files = FileManager.default
        func folders(in place: URL) -> [URL] {
            ((try? files.contentsOfDirectory(at: place, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        }
        let threads = folders(in: folder)
        // A subagent's proof belongs to the thread you see.
        let owners = Dictionary(threads.map { ($0.lastPathComponent, (try? work.owner(of: $0.lastPathComponent))??.thread ?? $0.lastPathComponent) }, uniquingKeysWith: { a, _ in a })
        var prs = try? work.pullRequests(of: open.union(owners.keys).union(owners.values))
        find(in: idle, prs ?? [:], folder)

        var proofs: [Proof] = []
        for place in folders(in: folder) {
            let thread = owners[place.lastPathComponent] ?? place.lastPathComponent
            if thread != place.lastPathComponent, let theirs = prs?[place.lastPathComponent] {
                let own = prs?[thread] ?? []
                prs?[thread] = own + theirs.filter { pr in !own.contains { $0.key == pr.key } }
            }
            for one in folders(in: place) where files.fileExists(atPath: one.appendingPathComponent(ProofFile.name).path) {
                let (file, proof, problems) = ProofFile.read(one, thread: thread)
                answer(one, problems)
                guard let file, var proof else {
                    // Its pictures were gone already.
                    if file?.found == true { try? files.removeItem(at: one) }
                    continue
                }
                let mine = prs?[thread] ?? []
                var notes = notes(one, for: proof, file, mine, github)
                link(&notes, proof, mine, taken: proofs.compactMap(\.pr))
                let key = proof.pr ?? notes.pr
                proof.pr = key
                notes.mergedAt = notes.mergedAt ?? key.flatMap { key in mine.first { $0.key == key }?.mergedAt ?? github[key]?.mergedAt }
                if let over = over(notes, key, mine, thread), now.timeIntervalSince(over) > Self.keptAfterwards {
                    try? files.removeItem(at: one)
                    if folders(in: place).isEmpty { try? files.removeItem(at: place) }
                    continue
                }
                if notes.mergedAt == nil { compare(&notes, proof, key.flatMap { github[$0]?.headSha }, now) }
                proof.freshness = notes.freshness ?? .unknown
                save(notes, in: one)
                proofs.append(proof)
            }
        }
        return (proofs, prs)
    }

    /// When the work of a proof was over. Reopening the pull request or the thread takes that back.
    private func over(_ notes: Notes, _ key: String?, _ prs: [T3Work.ThreadPR], _ thread: String) -> Date? {
        if let merged = notes.mergedAt { return merged }
        guard let key else { return (try? work.closedAt(thread)) ?? nil }
        return prs.first { $0.key == key && $0.state == "closed" }?.closedAt
    }

    /// Tells the agent what PRBar thinks of its proof, in a file next to it.
    private func answer(_ place: URL, _ problems: [String]) {
        let text = problems.isEmpty ? "OK. PRBar shows this before and after now.\n"
            : "Fix these in proof.json:\n" + problems.map { "- \($0)\n" }.joined()
        let file = place.appendingPathComponent(Self.checkName)
        // An agent may remove the last answer to wait for the next one.
        guard checked[place.path] != text || !FileManager.default.fileExists(atPath: file.path) else { return }
        checked[place.path] = text
        try? Data(text.utf8).write(to: file, options: .atomic)
    }

    // MARK: The code it's about

    private func notes(_ place: URL, for proof: Proof, _ file: ProofFile, _ prs: [T3Work.ThreadPR], _ github: [String: PullRequest]) -> Notes {
        let saved = (try? Data(contentsOf: place.appendingPathComponent(Self.notesName))).flatMap { try? JSONDecoder().decode(Notes.self, from: $0) }
        // Dates lose a fraction on their way through a file.
        if let saved, abs(saved.savedAt.timeIntervalSince(proof.savedAt)) < 0.01 { return saved }
        var notes = Notes(savedAt: proof.savedAt, pr: saved?.pr)
        guard !proof.isFound, let folder = file.folder.map({ ($0 as NSString).expandingTildeInPath }) else { return notes }
        notes.folder = folder
        notes.repository = ProofCode.repository(of: folder)
        notes.base = file.base ?? proof.pr.flatMap { key in prs.first { $0.key == key }?.base }
        if let commit = file.commit, let repository = notes.repository {
            notes.code = ProofCode.state(of: commit, base: notes.base, repository: repository)
        } else {
            notes.code = ProofCode.state(of: folder, base: notes.base)
        }
        return notes
    }

    /// Work that had no pull request yet when the proof was made: the one its thread opened since.
    private func link(_ notes: inout Notes, _ proof: Proof, _ prs: [T3Work.ThreadPR], taken: [String]) {
        guard proof.pr == nil, notes.pr == nil else { return }
        let free = prs.filter { $0.isOpen && !taken.contains($0.key) }
        if free.count == 1 { notes.pr = free[0].key }
    }

    /// Looks whether the work changed since: in its pull request, or in the agent's folder while there is none.
    private func compare(_ notes: inout Notes, _ proof: Proof, _ head: String?, _ now: Date) {
        guard let code = notes.code else { return notes.freshness = .unknown }
        let isChanged: Bool?
        if notes.pr ?? proof.pr != nil {
            // The same commit gives the same answer.
            guard let head, head != notes.compared, let repository = notes.repository else { return }
            isChanged = ProofCode.state(of: head, base: notes.base, repository: repository).map(code.differs)
            if isChanged != nil { notes.compared = head }
        } else {
            // Once a minute, and right away for one that was just handed over.
            guard notes.freshness == nil || now.timeIntervalSince(comparedAt[proof.id] ?? .distantPast) > 60, let folder = notes.folder else { return }
            comparedAt[proof.id] = now
            isChanged = ProofCode.state(of: folder, base: notes.base).map { ProofCode.differs($0, from: code, in: folder) }
        }
        notes.freshness = isChanged.map { $0 ? .changed : .current } ?? .unknown
    }

    private func save(_ notes: Notes, in place: URL) {
        let file = place.appendingPathComponent(Self.notesName)
        guard let data = try? JSONEncoder.sorted.encode(notes), (try? Data(contentsOf: file)) != data else { return }
        try? data.write(to: file, options: .atomic)
    }

    // MARK: In messages

    /// Looks for a before and after in the last message of agents that just stopped, and copies its pictures at once.
    private func find(in idle: [String: Date], _ prs: [String: [T3Work.ThreadPR]], _ folder: URL) {
        for (thread, active) in idle where searched[thread] != active {
            guard let message = try? work.lastMessage(in: thread) else { continue }
            searched[thread] = active
            let mine = prs[thread] ?? []
            // What it says after a merge is mostly about that.
            guard mine.isEmpty || mine.contains(where: \.isOpen) else { continue }
            for file in ProofFinder.proofs(in: message) {
                // A table in a thread without a pull request can be about anything; two pictures can't.
                guard !mine.isEmpty || file.picture != nil || file.before?.image != nil else { continue }
                guard let data = try? JSONEncoder.sorted.encode(file) else { continue }
                let name = "found-" + SHA256.hash(data: data).prefix(5).map { String(format: "%02x", $0) }.joined()
                let place = folder.appendingPathComponent(thread).appendingPathComponent(name)
                guard !FileManager.default.fileExists(atPath: place.path) else { continue }
                try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
                try? data.write(to: place.appendingPathComponent(ProofFile.name), options: .atomic)
            }
        }
    }
}

private extension JSONEncoder {
    /// The same value always gives the same text.
    static var sorted: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}
