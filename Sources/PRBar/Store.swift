import AppKit
import ServiceManagement

/// Polls every source, links agents to PRs, and publishes the result for the panel and menu bar title.
final class Store: ObservableObject {
    struct Row: Identifiable, Equatable {
        let pr: PullRequest
        let agents: [Agent]
        /// The most recently active chat on this PR, running or ended, for the "open chat" button.
        let latestChat: Agent?
        var id: String { pr.key }
    }

    struct LinkedAgent: Identifiable, Equatable {
        let agent: Agent
        let pr: PullRequest?
        var id: String { agent.id }
    }

    /// The counts shown in the menu bar, taken from exactly what the panel lists.
    struct Counts: Equatable {
        var needsYou = 0, ready = 0, drafts = 0, failing = 0
        /// Main agents working or watching, and every running subagent under any agent.
        var agentsRunning = 0, subagentsRunning = 0
    }

    @Published private(set) var ready: [Row] = []
    @Published private(set) var drafts: [Row] = []
    /// Your PRs merged in the last few days, newest first.
    @Published private(set) var merged: [Row] = []
    @Published private(set) var agents: [LinkedAgent] = []
    /// Agents waiting on you (a permission, question or approval), newest first: the "Your turn" section.
    @Published private(set) var yourTurn: [LinkedAgent] = []
    /// Other people's PRs waiting for your review, and ones you reviewed that got new commits since.
    @Published private(set) var reviewRequested: [ReviewPR] = []
    @Published private(set) var reviewUpdated: [ReviewPR] = []
    @Published private(set) var counts = Counts()
    @Published private(set) var githubError: String?
    /// Nil also without a claude.ai login: then there are simply no cloud sessions.
    @Published private(set) var cloudError: String?
    @Published private(set) var reviewError: String?
    @Published private(set) var githubUpdated: Date?
    /// A refresh from the panel's button is running; it shows a spinner.
    @Published private(set) var refreshing = false
    @Published private(set) var openAtLogin = SMAppService.mainApp.status == .enabled

    /// Called on the main thread after an update that changed what the panel shows.
    var onChange: (() -> Void)?

    private(set) var prs: [PullRequest] = []
    private(set) var mergedPRs: [PullRequest] = []
    private(set) var localAgents: [Agent] = []
    private(set) var cloudAgents: [Agent] = []
    private(set) var codexAgents: [Agent] = []
    private(set) var antigravityAgents: [Agent] = []
    private var history: [Agent] = []
    private var t3Chats: [T3Agents.Chat] = []
    /// Claude Code and Codex sessions T3 Code runs, by session id, with the link to their T3 thread.
    var t3ThreadURLs: [String: URL] = [:]

    private let local = LocalAgents()
    private let cloud = CloudAgents()
    private let codex = CodexAgents()
    private let t3 = T3Agents()
    private let antigravity = AntigravityAgents()
    private let sessionHistory = SessionHistory()
    private let localQueue = DispatchQueue(label: "prbar.local")
    private let githubQueue = DispatchQueue(label: "prbar.github")
    private let cloudQueue = DispatchQueue(label: "prbar.cloud")
    private let codexQueue = DispatchQueue(label: "prbar.codex")
    private let t3Queue = DispatchQueue(label: "prbar.t3")
    private let antigravityQueue = DispatchQueue(label: "prbar.antigravity")
    private let historyQueue = DispatchQueue(label: "prbar.history")
    private var githubInFlight = false
    /// Sources still polling; a slow poll is skipped rather than queued behind itself.
    private var polling = Set<String>()
    private var refreshStarted = Date.distantPast
    private var menuOpen = false
    private var publishPending = false
    private var lastRedraw = Date.distantPast
    /// The review queue changed since the last publish, which the notifier has to see.
    private var reviewChanged = false
    private var timers: [Timer] = []

    // GitHub's API is rate limited and PRs change slowly; a failure (often no network yet at login)
    // is retried after 5 seconds, then less often.
    private var githubBackoff = Backoff(interval: 45, retry: 5, maxDelay: 45)
    private var githubDue = Date.distantPast
    // Cloud sessions change by the minute. Without a login there's nothing to ask for, and a failing
    // endpoint (it's internal and may change) is asked less and less often.
    private var cloudBackoff = Backoff(interval: 15, retry: 30, maxDelay: 300)
    private var cloudDue = Date.distantPast
    private var cloudUpdated: Date?
    private static let noLoginRecheck: TimeInterval = 300
    /// Cloud sessions older than this are dropped while the source fails, rather than shown as current.
    private static let cloudStaleAfter: TimeInterval = 600

    func start() {
        // SwiftUI updates an open Menu's items whenever the panel redraws, and that closes an open
        // submenu (the gear menu's "Notify Me When"), so updates wait until the menu closes.
        let center = NotificationCenter.default
        // Only top-level menus count, so a submenu closing can't let updates through early.
        center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] n in
            guard (n.object as? NSMenu)?.supermenu == nil else { return }
            self?.menuOpen = true
        }
        center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, (n.object as? NSMenu)?.supermenu == nil else { return }
            self.menuOpen = false
            if self.publishPending { self.publish() }
        }
        // Agents change by the second; PRs don't, and GitHub's API is rate limited.
        schedule(every: 1) { [weak self] in
            guard let self else { return }
            self.refreshLocal()
            if Date() >= self.githubDue { self.refreshGitHub() }
            if Date() >= self.cloudDue { self.refreshCloud() }
        }
        schedule(every: 2) { [weak self] in self?.refreshCodex() }
        schedule(every: 2) { [weak self] in self?.refreshT3() }
        schedule(every: 2) { [weak self] in self?.refreshAntigravity() }
        schedule(every: 60) { [weak self] in self?.refreshHistory() }
    }

    func refreshAll() {
        refreshing = true
        refreshStarted = Date()
        refreshLocal(); refreshGitHub(); refreshCloud(); refreshCodex(); refreshT3(); refreshAntigravity()
    }

    func setOpenAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("PRBar: login item toggle failed: \(error)")
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func schedule(every interval: TimeInterval, _ block: @escaping () -> Void) {
        block()
        let t = Timer(timeInterval: interval, repeats: true) { _ in block() }
        RunLoop.main.add(t, forMode: .common)
        timers.append(t)
    }

    // MARK: Refresh

    private func refreshLocal() {
        guard polling.insert("local").inserted else { return }
        localQueue.async { [weak self] in
            guard let self else { return }
            let agents = self.local.poll()
            DispatchQueue.main.async {
                self.polling.remove("local")
                // An agent finishing a turn has often just pushed, so pull fresh PR state right away.
                let finished = self.localAgents.contains { old in
                    old.state == .working && agents.first { $0.id == old.id }?.state != .working
                }
                self.localAgents = agents
                if finished { self.refreshGitHub() }
                self.publish()
            }
        }
    }

    private func refreshGitHub() {
        guard !githubInFlight else { return }
        githubInFlight = true
        githubQueue.async { [weak self] in
            let result = Result { try GitHub.fetchMyPRs() }
            // Without your PRs (no network, no login), the review queue would fail the same way.
            let review = result.flatMap { _ in Result { try GitHub.fetchReviewQueue() } }
            DispatchQueue.main.async {
                guard let self else { return }
                self.githubInFlight = false
                switch result {
                case .success(let mine):
                    self.prs = mine.open; self.mergedPRs = mine.merged
                    self.githubError = nil; self.githubUpdated = Date()
                    self.githubBackoff.succeeded()
                case .failure(let e):
                    // The last PRs stay listed; the footer says how old they are.
                    self.githubError = GitHub.describe(e)
                    self.githubBackoff.failed()
                }
                self.githubDue = Date().addingTimeInterval(self.githubBackoff.delay)
                if case .success = result { self.setReview(review) }
                self.publish()
                self.endRefreshing()
            }
        }
    }

    /// GitHub is the slowest source, so the spinner stops when it's back, but stays up long enough
    /// to register as a response to the click.
    private func endRefreshing() {
        guard refreshing else { return }
        let wait = max(0, 0.6 + refreshStarted.timeIntervalSinceNow)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.refreshing = false }
    }

    private func setReview(_ result: Result<(requested: [ReviewPR], updated: [ReviewPR]), Error>) {
        switch result {
        case .success(let queue):
            if reviewRequested != queue.requested || reviewUpdated != queue.updated {
                reviewRequested = queue.requested
                reviewUpdated = queue.updated
                reviewChanged = true
            }
            reviewError = nil
        case .failure(let e): reviewError = GitHub.describe(e)
        }
    }

    private func refreshCloud() {
        guard polling.insert("cloud").inserted else { return }
        cloudDue = .distantFuture  // until this poll answers
        cloudQueue.async { [weak self] in
            guard let self else { return }
            let result = Result { try self.cloud.poll() }
            DispatchQueue.main.async {
                self.polling.remove("cloud")
                self.applyCloud(result)
                self.publish()
            }
        }
    }

    func applyCloud(_ result: Result<[Agent], Error>, now: Date = Date()) {
        switch result {
        case .success(let agents):
            cloudAgents = agents; cloudError = nil; cloudUpdated = now
            cloudBackoff.succeeded()
            cloudDue = now.addingTimeInterval(cloudBackoff.delay)
        case .failure(CloudAgents.Failure.noLogin):
            // Not signed in to claude.ai in Claude Code: there are no cloud sessions to show.
            cloudAgents = []; cloudError = nil; cloudUpdated = nil
            cloudDue = now.addingTimeInterval(Self.noLoginRecheck)
        case .failure(let e):
            cloudError = "\(e)"
            cloudBackoff.failed()
            cloudDue = now.addingTimeInterval(cloudBackoff.delay)
            if let updated = cloudUpdated, now.timeIntervalSince(updated) > Self.cloudStaleAfter { cloudAgents = [] }
        }
    }

    private func refreshCodex() {
        guard polling.insert("codex").inserted else { return }
        codexQueue.async { [weak self] in
            guard let self else { return }
            let agents = self.codex.poll()
            DispatchQueue.main.async {
                self.polling.remove("codex")
                self.codexAgents = agents
                self.publish()
            }
        }
    }

    private func refreshT3() {
        guard polling.insert("t3").inserted else { return }
        t3Queue.async { [weak self] in
            guard let self else { return }
            let snapshot = self.t3.poll()
            DispatchQueue.main.async {
                self.polling.remove("t3")
                let workingIDs = Set(snapshot.chats.filter { $0.agent.state == .working }.map { $0.agent.id })
                let finished = self.t3Chats.contains { $0.agent.state == .working && !workingIDs.contains($0.agent.id) }
                self.t3Chats = snapshot.chats
                self.t3ThreadURLs = snapshot.threadURLs
                if finished { self.refreshGitHub() }
                self.publish()
            }
        }
    }

    private func refreshAntigravity() {
        guard polling.insert("antigravity").inserted else { return }
        antigravityQueue.async { [weak self] in
            guard let self else { return }
            let agents = self.antigravity.poll()
            DispatchQueue.main.async {
                self.polling.remove("antigravity")
                let finished = self.antigravityAgents.contains { old in
                    old.state == .working && agents.first { $0.id == old.id }?.state != .working
                }
                self.antigravityAgents = agents
                if finished { self.refreshGitHub() }
                self.publish()
            }
        }
    }

    private func refreshHistory() {
        historyQueue.async { [weak self] in
            guard let self else { return }
            let past = self.sessionHistory.poll() + self.codex.history() + self.antigravity.history()
            DispatchQueue.main.async {
                self.history = past
                self.publish()
            }
        }
    }

    private func publish() {
        guard !menuOpen else { publishPending = true; return }
        publishPending = false
        let rows = link()
        let linked = sortAgents(visibleAgents()).map { LinkedAgent(agent: $0, pr: match($0)) }
        let turn = linked.filter { $0.agent.state == .needsYou }
            .sorted { ($0.agent.lastActivity ?? .distantPast) > ($1.agent.lastActivity ?? .distantPast) }
        let ready = rows.open.filter { !$0.pr.isDraft }
        let drafts = rows.open.filter { $0.pr.isDraft }
        let counts = Counts(
            needsYou: turn.count,
            ready: ready.count,
            drafts: drafts.count,
            // Red in the panel: a red ✗ for failing CI or red "conflicts" text.
            failing: prs.filter { $0.ci == .failing || $0.mergeable == "CONFLICTING" }.count,
            agentsRunning: linked.filter { $0.agent.state == .working || $0.agent.state == .watching }.count,
            subagentsRunning: linked.reduce(0) { $0 + $1.agent.runningSubagents }
        )

        // Local sources poll every second or two and mostly find nothing new; assigning an unchanged
        // value would still redraw the panel and rerun everything that watches the store.
        var changed = reviewChanged
        reviewChanged = false
        func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<Store, Value>, _ value: Value) {
            guard self[keyPath: path] != value else { return }
            self[keyPath: path] = value
            changed = true
        }
        set(\.ready, ready)
        set(\.drafts, drafts)
        set(\.merged, rows.merged)
        set(\.agents, linked)
        set(\.yourTurn, turn)
        set(\.counts, counts)
        if changed {
            lastRedraw = Date()
            onChange?()
        } else if -lastRedraw.timeIntervalSinceNow > 20 {
            // Rows show "3m ago" style times, which only move on a redraw.
            lastRedraw = Date()
            objectWillChange.send()
        }
    }

    /// Active local chats, plus cloud sessions on an open PR or active in the last few days.
    private func visibleAgents() -> [Agent] {
        let listedT3 = t3Chats.filter(\.listed)
        let nativeIDs = Set(listedT3.flatMap(\.nativeSessionIDs))
        let standalone = (localAgents + codexAgents + antigravityAgents).filter { !nativeIDs.contains($0.id) }
        return standalone.map(openedWhereItRuns) + listedT3.map(\.agent)
            + cloudAgents.filter { match($0) != nil || isRecent($0) }
    }

    /// A Claude Code or Codex session that T3 Code runs (its own chats' subagents included) opens at
    /// its T3 thread; only T3 can show it, since it has no terminal tab and no chat of its own.
    func openedWhereItRuns(_ agent: Agent) -> Agent {
        guard agent.kind == .local || agent.kind == .codex, let url = t3ThreadURLs[agent.id] else { return agent }
        return agent.hostedByT3(at: url)
    }

    // MARK: Linking

    func link() -> (open: [Row], merged: [Row]) {
        // An agent belongs to its open PR first; merged PRs only get the ones no open PR claims.
        let linkable = { (agent: Agent) in self.match(agent) ?? self.match(agent, in: self.mergedPRs) }
        let live = visibleAgents()
        var byPR: [String: [Agent]] = [:]
        for agent in live {
            if let pr = linkable(agent) { byPR[pr.key, default: []].append(agent) }
        }
        // T3 owns opening its own chats, even if the provider also exposes their transcripts.
        let liveIDs = Set(live.map(\.id))
        var pastByPR: [String: [Agent]] = [:]
        var t3NativeIDsByPR: [String: Set<String>] = [:]
        for chat in t3Chats {
            guard let pr = linkable(chat.agent) else { continue }
            t3NativeIDsByPR[pr.key, default: []].formUnion(chat.nativeSessionIDs)
            if !liveIDs.contains(chat.agent.id) { pastByPR[pr.key, default: []].append(chat.agent) }
        }
        for agent in history where !liveIDs.contains(agent.id) {
            if let pr = linkable(agent) { pastByPR[pr.key, default: []].append(openedWhereItRuns(agent)) }
        }

        func row(_ pr: PullRequest) -> Row {
            let agents = byPR[pr.key] ?? []
            let latest = (agents + (pastByPR[pr.key] ?? [])).filter {
                t3NativeIDsByPR[pr.key]?.contains($0.id) != true
            }.max {
                ($0.lastActivity ?? .distantPast) < ($1.lastActivity ?? .distantPast)
            }
            return Row(pr: pr, agents: sortAgents(agents), latestChat: latest)
        }

        let open = prs.map(row)
            .enumerated()
            .sorted { a, b in
                let (pa, pb) = (priority(a.element), priority(b.element))
                return pa != pb ? pa < pb : a.offset < b.offset
            }
            .map(\.element)
        return (open, mergedPRs.map(row))
    }

    func match(_ agent: Agent) -> PullRequest? { match(agent, in: prs) }

    private func match(_ agent: Agent, in prs: [PullRequest]) -> PullRequest? {
        Linker.match(agent, in: prs, ticket: ticket(of:))
    }

    /// Branch → ticket id, since linking runs on every poll for every agent and every PR.
    private var branchTickets: [String: String?] = [:]

    private func ticket(of branch: String) -> String? {
        if let t = branchTickets[branch] { return t }
        if branchTickets.count > 2000 { branchTickets = [:] }
        let t = ticketID(in: branch)
        branchTickets[branch] = t
        return t
    }

    private func isRecent(_ agent: Agent) -> Bool {
        agent.state == .working || agent.state == .watching || (agent.lastActivity.map { -$0.timeIntervalSinceNow < 3 * 86400 } ?? false)
    }

    private func sortAgents(_ agents: [Agent]) -> [Agent] {
        agents.sorted {
            $0.state != $1.state ? $0.state < $1.state : ($0.lastActivity ?? .distantPast) > ($1.lastActivity ?? .distantPast)
        }
    }

    /// Lower sorts first: things waiting on you, then broken, then review feedback, then in progress.
    private func priority(_ row: Row) -> Int {
        if row.agents.contains(where: { $0.state == .needsYou }) { return 0 }
        if row.pr.ci == .failing || row.pr.mergeable == "CONFLICTING" { return 1 }
        if row.pr.reviewDecision == "CHANGES_REQUESTED" || row.pr.unresolvedThreads > 0 { return 2 }
        if row.agents.contains(where: { $0.state == .working || $0.state == .watching }) { return 3 }
        return 4
    }

    // MARK: Debugging

    /// Polls every source once, synchronously, and publishes the result.
    func loadOnce() {
        localAgents = local.poll()
        codexAgents = codex.poll()
        let snapshot = t3.poll()
        t3Chats = snapshot.chats
        t3ThreadURLs = snapshot.threadURLs
        antigravityAgents = antigravity.poll()
        history = sessionHistory.poll() + codex.history() + antigravity.history()
        do {
            (prs, mergedPRs) = try GitHub.fetchMyPRs()
            githubUpdated = Date()
            setReview(Result { try GitHub.fetchReviewQueue() })
        } catch { githubError = GitHub.describe(error) }
        applyCloud(Result { try cloud.poll() })
        publish()
    }

    /// Fills the panel with the made-up data in `Demo`, for the README screenshots.
    func loadDemo() {
        prs = Demo.prs
        mergedPRs = Demo.merged
        localAgents = Demo.localAgents
        cloudAgents = Demo.cloudAgents
        codexAgents = Demo.codexAgents
        t3Chats = []
        t3ThreadURLs = [:]
        antigravityAgents = []
        history = []
        (reviewRequested, reviewUpdated) = GitHub.sortedReviewQueue(requested: Demo.reviewRequested, reviewed: Demo.reviewUpdated)
        githubUpdated = Date(timeIntervalSinceNow: -12)
        publish()
    }

    /// `PRBar --dump`: poll every source once and print what the panel would show.
    func dump() {
        loadOnce()
        print("counts: \(counts)")
        for row in ready + drafts {
            let pr = row.pr
            print("#\(pr.number) ci=\(pr.ci) review=\(pr.reviewDecision ?? "-") threads=\(pr.unresolvedThreads) \(pr.mergeable) draft=\(pr.isDraft) agents=\(row.agents.map { "\($0.state)" }) latest=\(row.latestChat.map { "[\($0.source)\($0.running ? " running" : "")] \($0.name) \(relativeTime($0.lastActivity))" } ?? "-")")
        }
        for row in merged {
            print("#\(row.pr.number) merged \(relativeTime(row.pr.mergedAt)) ago latest=\(row.latestChat.map { "[\($0.source)] \($0.name)" } ?? "-")")
        }
        print("-- review: \(reviewError ?? "ok")")
        for r in reviewRequested + reviewUpdated {
            print("  \(r.pr.repo)#\(r.pr.number) by \(r.pr.author) requested=\(relativeTime(r.requestedAt)) mine=\(r.myReview ?? "-") newCommits=\(r.hasNewCommits) \(r.pr.title)")
        }
        print("-- agents")
        for a in agents {
            print("  \(a.agent.state) [\(a.agent.source)] \(a.agent.name) \(a.pr.map { "#\($0.number)" } ?? "-") \(relativeTime(a.agent.lastActivity)) worktree=\(a.agent.worktree ?? "-")\(a.agent.hasCodeChanges ? " code-changes" : "")")
            if a.agent.finishedSubagents > 0 { print("      \(a.agent.finishedSubagents) subagents finished") }
            for s in a.agent.subagents {
                print("      \(s.watching ? "watching" : s.running ? "running" : "done") \(s.id) parent=\(s.parentID ?? "main") [\(s.type ?? "general")] \(s.name) \(relativeTime(s.lastActivity))")
            }
        }
    }
}
