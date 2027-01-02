import AppKit
import PRBarCore
import SwiftUI
import UniformTypeIdentifiers

/// Whether the Agents window can be seen, so polling stops while it can't.
final class AgentsWindowVisibility: ObservableObject {
    static let shared = AgentsWindowVisibility()
    @Published fileprivate(set) var visible = false
    /// It's the window you're in. One that stays open on another screen can be seen without you looking at it.
    @Published fileprivate(set) var looking = false
}

/// The Agents window: the chat with the CEO on the left, and what every agent is working on to the right.
final class AgentsWindow: NSObject, NSWindowDelegate {
    private let store: Store
    private let ceo: CEO
    private let work = AgentWork()
    private var timer: Timer?
    private var clickMonitor: Any?
    private var dragWait: Timer?
    /// The window's place before it went fullscreen, since closing it there doesn't bring that back.
    private var normalFrame: NSRect?
    /// Sliding into or out of fullscreen, when macOS makes another app active for a moment.
    private var changesFullScreen = false
    private var isOpened = false

    private lazy var window: NSWindow = {
        // Room for two agents side by side, on a screen that has it.
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
        let size = NSSize(width: min(1440, screen.width - 40), height: min(960, screen.height - 60))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        window.title = "Agents"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 720, height: 420)
        window.contentViewController = NSHostingController(rootView: AgentsView(store: store, work: work, ceo: ceo))
        window.setContentSize(size)
        window.center()
        window.setFrameAutosaveName("agentsWindow")
        window.delegate = self
        return window
    }()

    init(store: Store, ceo: CEO) {
        self.store = store
        self.ceo = ceo
        super.init()
        work.answers = ceo.answers
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.clickedOutside()
        }
    }

    /// Makes PRBar the app you're in. Plain `activate()` is only a request, which macOS turns down after a click
    /// on the menu bar icon or a key in the panel. The window then opens without getting your keys, and one
    /// in another Space stays there.
    private static func activate() { NSApp.activate(ignoringOtherApps: true) }

    private var isFullScreen: Bool { window.styleMask.contains(.fullScreen) }

    /// Goes to the window when it's fullscreen in a Space you're not in, and says whether it was.
    func goToFullScreen() -> Bool {
        // The window isn't made before you open it.
        guard isOpened, window.isVisible, isFullScreen, !window.isOnActiveSpace else { return false }
        show()
        return true
    }

    func show() {
        isOpened = true
        Self.installMenu()
        // Fullscreen, it has a Space of its own to go to.
        if window.isVisible, isFullScreen {
            Self.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }
        // On top of an app in fullscreen, where the menu bar was clicked, instead of sliding to the desktop.
        // An app with a Dock icon can't do that.
        if !window.isVisible { NSApp.setActivationPolicy(.accessory) }
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        Self.activate()
        changesFullScreen = false
        if let normalFrame, !window.styleMask.contains(.fullScreen) {
            window.setFrame(normalFrame, display: false)
            self.normalFrame = nil
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        setVisible(true)
        // Only now, since a window that may go fullscreen itself doesn't open over another one's.
        DispatchQueue.main.async { [window] in window.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary] }
        // Some clicks, such as on another menu bar icon, leave PRBar the active app.
        if clickMonitor == nil {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                self?.clickedOutside()
            }
        }
    }

    /// Hides the window like the menu bar panel. It's only taken off the screen, so it comes back as it
    /// was, and the CEO keeps working. While you approve the CEO in the browser it stays, and so does a
    /// fullscreen window: it's in nobody's way in its own Space, and only you take it out of there.
    private func clickedOutside() {
        guard window.isVisible, !isFullScreen, !changesFullScreen, ceo.connection != .connecting else { return }
        // The click may start dragging an image over here, so wait and see where the mouse is let go.
        guard NSEvent.pressedMouseButtons & 1 == 0 else {
            if dragWait == nil { waitForDrag() }
            return
        }
        hide()
    }

    private func waitForDrag() {
        let drags = NSPasteboard(name: .drag).changeCount
        dragWait = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] timer in
            guard let self, NSEvent.pressedMouseButtons & 1 == 0 else { return }
            timer.invalidate()
            self.dragWait = nil
            let dropped = NSPasteboard(name: .drag).changeCount != drags && self.window.frame.contains(NSEvent.mouseLocation)
            if dropped {
                Self.activate()
                self.window.makeKeyAndOrderFront(nil)
            } else if !NSApp.isActive || !self.window.frame.contains(NSEvent.mouseLocation) {
                self.hide()
            }
        }
    }

    private func hide() {
        guard window.isVisible, !isFullScreen else { return }
        window.orderOut(nil)
        hidden()
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        changesFullScreen = true
        normalFrame = window.frame
        // Fullscreen, an app without a Dock icon gets no menu bar, not even with the mouse at the top. The
        // icon stays for as long as the window is fullscreen, so ⌘-Tab and the Dock lead back to it.
        NSApp.setActivationPolicy(.regular)
    }

    func windowWillExitFullScreen(_ notification: Notification) { changesFullScreen = true }

    func windowDidEnterFullScreen(_ notification: Notification) {
        // It stays in its Space when you go to another one.
        window.collectionBehavior = .fullScreenPrimary
        stayInFront()
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        stayInFront()
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) { changesFullScreen = false }

    private func stayInFront() {
        changesFullScreen = false
        if !NSApp.isActive { NSApp.activate() }
        window.makeKeyAndOrderFront(nil)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
        guard window.isVisible else { return changesFullScreen = false }
        normalFrame = nil
        stayInFront()
    }

    private func hidden() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        setVisible(false)
        // Giving up the Dock icon makes macOS pick another app to go to, so first let you get to the one you clicked.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            if let self, !self.window.isVisible { NSApp.setActivationPolicy(.accessory) }
        }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        setVisible(window.occlusionState.contains(.visible))
    }

    func windowWillClose(_ notification: Notification) { hidden() }

    func windowDidBecomeKey(_ notification: Notification) { updateLooking() }

    func windowDidResignKey(_ notification: Notification) { updateLooking() }

    /// New messages stay marked while you look at them, and count as read when you're done.
    private func updateLooking() {
        let looking = AgentsWindowVisibility.shared.visible && (window.isKeyWindow || window.attachedSheet != nil)
        guard looking != AgentsWindowVisibility.shared.looking else { return }
        AgentsWindowVisibility.shared.looking = looking
        if !looking { ceo.markRead() }
    }

    private func setVisible(_ visible: Bool) {
        defer { updateLooking() }
        guard visible != AgentsWindowVisibility.shared.visible else { return }
        AgentsWindowVisibility.shared.visible = visible
        timer?.invalidate()
        timer = nil
        guard visible else { return }
        refresh()
        ceo.checkConnection()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func refresh() { work.refresh(store.agents.map(\.agent)) }

    /// A menu bar app shows no menus unless it's fullscreen, but ⌘C, ⌘V, ⌘Z and ⌘W only work when a menu has them.
    private static func installMenu() {
        guard NSApp.mainMenu == nil else { return }
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let app = NSMenu(title: "PRBar")
        app.addItem(withTitle: "Quit PRBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")

        let menu = NSMenu()
        let view = NSMenu(title: "View")
        let fullScreen = view.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        for submenu in [app, edit, view, window] {
            let item = NSMenuItem()
            item.submenu = submenu
            menu.addItem(item)
        }
        NSApp.mainMenu = menu
    }
}

struct AgentsView: View {
    @ObservedObject var store: Store
    @ObservedObject var work: AgentWork
    @ObservedObject var ceo: CEO
    @ObservedObject private var ledger: Ledger
    @ObservedObject private var settler: Settler
    @ObservedObject private var proofs: ProofStore
    @ObservedObject private var threads = Threads.shared
    @AppStorage(BoardSide.key) private var side = BoardSide.working
    /// Where the cards are.
    @State private var places = Arrangement()
    /// When your mouse last moved over the cards. They stay put for a moment after that.
    @State private var pointedAt: Date?
    private static let holdTime: TimeInterval = 5
    /// The agent whose work fills the window, by id.
    @State private var viewing: String?

    init(store: Store, work: AgentWork, ceo: CEO) {
        self.store = store
        self.work = work
        self.ceo = ceo
        ledger = ceo.ledger
        settler = ceo.settler
        proofs = ceo.proofs
    }

    /// Opens a thread's agent here. One that isn't open any more shows what was decided in it, or its chat in T3 Code.
    private func open(_ thread: String) {
        if store.agents.contains(where: { $0.id == "t3:\(thread)" }) || !ceo.ledger.decisions(in: thread).isEmpty {
            viewing = "t3:\(thread)"
        } else if let url = T3Agents.threadURL(threadID: thread) {
            NSWorkspace.shared.open(url)
        }
    }

    var body: some View {
        GeometryReader { window in
            HStack(spacing: 0) {
                CEOChat(ceo: ceo).frame(width: Self.chatWidth(in: window.size.width))
                Divider()
                board.overlay {
                    if let linked = store.agents.first(where: { $0.id == viewing }) {
                        WorkViewer(linked: linked, summary: work.summary(of: linked.agent), slots: slots(of: linked.agent), answers: ceo.answers, ledger: ceo.ledger,
                                   isInChat: ceo.hasEntry, showInChat: { ceo.showing = $0 }, takeBack: { ceo.takeBack(String(linked.id.dropFirst(3))) },
                                   settle: Settler.canSettle(linked.agent) ? { settleFromView(linked) } : nil) { shot in
                                ceo.openInPRBar = OpenChat(place: .prbar, agent: linked.id, title: linked.agent.name,
                                                           project: linked.agent.projectTitle, source: linked.agent.source,
                                                           shot: shot?.path, shotAt: shot?.at)
                            } close: {
                                viewing = nil
                            }
                            // A badge can go straight from one agent to another.
                            .id(linked.id)
                            .onDisappear { if ceo.openInPRBar?.agent == linked.id { ceo.closedInPRBar() } }
                    } else if let thread = viewing.map({ String($0.dropFirst(3)) }), let title = ceo.ledger.decisions(in: thread).first?.title {
                        ClosedThreadView(thread: thread, title: title, ledger: ceo.ledger, isInChat: ceo.hasEntry, show: { ceo.showing = $0 }) { viewing = nil }
                            .id(thread)
                    }
                }
            }
        }
        .environmentObject(proofs)
        .frame(minWidth: 720, minHeight: 420)
        .overlay { ImageOverlay(viewer: .shared) }
        .onChange(of: store.agents, initial: true) { _, agents in
            threads.update(agents.map(\.agent))
            arrange()
        }
        .onChange(of: settler.entries.keys.sorted()) { arrange() }
        .onChange(of: pictured) { arrange() }
        // Once your mouse has been still for a moment, or left the cards, they go where they belong.
        .task(id: pointedAt) {
            settler.isHeld = pointedAt != nil
            guard pointedAt != nil else { return arrange() }
            try? await Task.sleep(for: .seconds(Self.holdTime))
            if !Task.isCancelled { pointedAt = nil }
        }
        .onChange(of: threads.opening) { _, id in
            guard let id else { return }
            threads.opening = nil
            open(id)
        }
        .onChange(of: work.lastViewed, initial: true) { _, viewed in ceo.openInT3 = viewed }
    }

    /// The chat's share of the window, within what's comfortable to read.
    static func chatWidth(in window: CGFloat) -> CGFloat { min(max(window * 0.29, 320), 620).rounded() }

    /// The agents in the order they need attention. One whose own turn is over but has a subagent
    /// running still counts as working. Sessions a script started through the SDK are only counted.
    struct Groups {
        var needsYou: [Store.LinkedAgent] = []
        var working: [Store.LinkedAgent] = []
        var idle: [Store.LinkedAgent] = []
        /// How many SDK sessions are running.
        var sdkRunning = 0

        var isEmpty: Bool { needsYou.isEmpty && working.isEmpty && idle.isEmpty }

        init(_ agents: [Store.LinkedAgent]) {
            for linked in agents {
                if linked.agent.source == Agent.sdkSource {
                    if linked.agent.state != .idle || linked.agent.runningSubagents > 0 { sdkRunning += 1 }
                    continue
                }
                switch linked.agent.state {
                case .needsYou: needsYou.append(linked)
                case .working, .watching: working.append(linked)
                case .idle where linked.agent.runningSubagents > 0: working.append(linked)
                case .idle: idle.append(linked)
                }
            }
            // One that waits isn't done, so it comes before those that are.
            idle = idle.filter(\.agent.isWaiting) + idle.filter { !$0.agent.isWaiting }
        }
    }

    /// The agents whose card has a picture, or the before and after of their work.
    private var pictured: Set<String> {
        Set(store.agents.map(\.agent).filter { !work.summary(of: $0).shots.isEmpty || $0.state != .working && !slots(of: $0).isEmpty }.map(\.id))
    }

    private func arrange() {
        let next = Arrangement(Groups(store.agents), held: pointedAt == nil ? nil : places, kept: settler.kept, last: places, pictured: pictured)
        if next != places { places = next }
    }

    private func slots(of agent: Agent) -> [ProofStore.Slot] {
        agent.id.hasPrefix("t3:") ? proofs.slots(of: String(agent.id.dropFirst(3))) : []
    }

    private func settleFromView(_ linked: Store.LinkedAgent) {
        settler.settle(linked, work.summary(of: linked.agent), fromView: true)
        viewing = nil
    }

    /// The agents at these places, as they are now, or as they were when you settled them.
    private func agents(_ ids: [String]) -> [Store.LinkedAgent] {
        ids.compactMap { id in store.agents.first { $0.id == id } ?? settler.entries[id]?.linked }
    }

    private var board: some View {
        let groups = Groups(store.agents), shown = side == .working ? places.working : places.idle
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if groups.isEmpty, settler.entries.isEmpty { EmptyLine(text: "No agents on this Mac right now") }
                cards("Needs you", agents(places.needsYou), count: groups.needsYou.count, .needsYou)
                // On its own, the switch above says what it is.
                cards(places.needsYou.isEmpty ? nil : side.title, agents(shown), count: side == .working ? groups.working.count : groups.idle.count,
                      side == .working ? .working : .idle)
                if shown.isEmpty, !groups.isEmpty { EmptyLine(text: side.empty) }
            }
            .padding(16)
        }
        // Each side starts at its top.
        .id(side)
        .onContinuousHover { phase in
            guard case .active = phase else { return pointedAt = nil }
            // Not at every step of the mouse.
            if pointedAt.map({ -$0.timeIntervalSinceNow > 0.5 }) ?? true { pointedAt = Date() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                SideSwitch(side: $side, working: groups.working.count, idle: groups.idle.count)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .trailing) { SDKCount(running: groups.sdkRunning).padding(.trailing, 16) }
                    .frame(height: 38)
                Divider()
            }
            .frame(maxWidth: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                ForEach(settler.entries.values.filter(\.fromView).sorted { $0.linked.id < $1.linked.id }, id: \.linked.id) { entry in
                    SettleStatus(entry: entry, showsTitle: true) { settler.undo(entry.linked.id) }
                }
            }
            .padding(18)
        }
    }

    @ViewBuilder private func cards(_ title: String?, _ agents: [Store.LinkedAgent], count: Int, _ indicator: Indicator) -> some View {
        if !agents.isEmpty {
            let visible = agents.filter { !work.summary(of: $0.agent).isEmpty || settler.entries[$0.id] != nil }
            let inOrder = visible.filter { places.pictured.contains($0.id) } + visible.filter { !places.pictured.contains($0.id) }
            VStack(alignment: .leading, spacing: 8) {
                if let title { BoardHeader(title: title, count: count, indicator: indicator) }
                CardGrid(spacing: 14, rowSpacing: 14) {
                    ForEach(inOrder) { linked in
                        let entry = settler.entries[linked.id]
                        WorkCard(linked: linked, summary: entry?.summary ?? work.summary(of: linked.agent),
                                 // While it works, you see how it's going instead.
                                 slots: linked.agent.state == .working || linked.agent.runningSubagents > 0 ? [] : slots(of: linked.agent),
                                 startedByCEO: ceo.chat.started.contains(linked.id),
                                 ceoInCharge: ledger.charge(of: String(linked.id.dropFirst(3))) != nil,
                                 settling: entry?.fromView == true && store.agents.contains { $0.id == linked.id } ? nil : entry,
                                 settle: Settler.canSettle(linked.agent) ? { settler.settle(linked, work.summary(of: linked.agent)) } : nil,
                                 undo: { settler.undo(linked.id) }) { viewing = linked.id }
                    }
                }
                // Mostly agents outside T3 Code, whose work can't be seen from here.
                CardGrid(rowSpacing: 0) {
                    ForEach(agents.filter { work.summary(of: $0.agent).isEmpty && settler.entries[$0.id] == nil }) { AgentRow(linked: $0, focused: false, showsProject: true) }
                }
            }
        }
    }
}

/// How many sessions a script started, which aren't shown themselves.
private struct SDKCount: View {
    let running: Int

    var body: some View {
        if running > 0 {
            Text("\(running) SDK")
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(.secondary)
                .help("\(running) Claude Code session\(running == 1 ? "" : "s") that a script started through the SDK")
                .accessibilityLabel("\(running) SDK agent\(running == 1 ? "" : "s") running")
        }
    }
}

private struct BoardHeader: View {
    let title: String
    let count: Int
    let indicator: Indicator

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(indicator == .needsYou ? indicator.color : .primary)
            Text(verbatim: "\(count)").font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.leading, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: Chat

private struct CEOChat: View {
    @ObservedObject var ceo: CEO
    /// Counts up to put the cursor in the text box.
    @State private var focus = 0
    @AppStorage(CEO.writesKey) private var writesOnItsOwn = true
    @State private var editingInstructions = false
    @State private var dropping = false
    /// The message you came to from a decision, lit up for a moment.
    @State private var marked: String?
    @State private var isAtEnd = true
    /// The newest message when you were last at the end of the chat.
    @State private var newestSeen: String?
    /// Messages that have been dealt with but show in full: you opened them, or dealt with them just now.
    @State private var unfolded: Set<String> = []
    /// Runs of them that list all their messages, by the first one's id.
    @State private var listed: Set<String> = []
    @ObservedObject private var window = AgentsWindowVisibility.shared

    private var isNew: Bool { ceo.chat.entries.isEmpty && ceo.queued.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if isNew { introduction } else { log }
            connection
            if let error = ceo.error { notice(error) }
            composer
        }
        .onDrop(of: [.image, .fileURL], isTargeted: $dropping) { providers in
            Task { ceo.add(await droppedImages(providers)) }
            return true
        }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 2)
                    .background(Color.accentColor.opacity(0.08))
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if editingInstructions { InstructionsEditor(ceo: ceo) { editingInstructions = false } }
        }
        .environment(\.openURL, OpenURLAction { url in
            openChatLink(url)
            return .handled
        })
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("CEO").font(.system(size: 13, weight: .semibold))
            Text(ceo.model.name).font(.system(size: 11)).foregroundStyle(.tertiary).help("The CEO runs on \(ceo.provider.name). Change it in the ••• menu.")
            Spacer()
            if ceo.working { Button("Stop") { ceo.stop() }.controlSize(.small) }
            Menu {
                Button("New Chat") { ceo.startOver() }.disabled(isNew || ceo.working)
                Button("Change the CEO's Access…") { ceo.connect() }.disabled(ceo.working || ceo.connection == .connecting)
                Divider()
                Menu("Runs On") {
                    ForEach(CEOProvider.allCases) { provider in
                        let installed = provider.isInstalled
                        Toggle(installed ? provider.name : "\(provider.name) (not installed)",
                               isOn: Binding(get: { ceo.provider == provider }, set: { _ in ceo.run(on: provider) }))
                            .disabled(!installed && ceo.provider != provider)
                    }
                }
                .disabled(ceo.working)
                Menu("Model") {
                    ForEach(ceo.provider.models) { model in
                        Toggle(model.name, isOn: Binding(get: { ceo.model == model }, set: { _ in ceo.use(model) }))
                    }
                }
                .disabled(ceo.working)
                Button("Instructions…") { editingInstructions = true }
                Toggle("Let the CEO Write to Me First", isOn: $writesOnItsOwn)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("CEO options")
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
    }

    private var introduction: some View {
        VStack(spacing: 6) {
            Text("Tell the CEO what you want done").font(.system(size: 13, weight: .medium))
            Text("It reads, messages, starts and stops your agents in T3 Code for you.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Quotes part of a message in the one you're writing.
    private func quote(_ text: String) {
        ceo.quote(text)
        focus += 1
    }

    private var log: some View {
        ScrollViewReader { proxy in
            messages(proxy)
                .onChange(of: ceo.showing) { _, id in
                    guard let id else { return }
                    ceo.showing = nil
                    if let run = ChatRow.run(with: id, in: ceo.chat.entries) { listed.insert(run) }
                    unfolded.insert(id)
                    // Once it has unfolded.
                    DispatchQueue.main.async { withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(id, anchor: .center) } }
                    marked = id
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        if marked == id { withAnimation { marked = nil } }
                    }
                }
        }
    }

    private struct Extent: Equatable {
        let isAtEnd: Bool
        let content, visible: CGFloat
    }

    private static let whole = "whole chat"

    private func messages(_ proxy: ScrollViewProxy) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(ChatRow.rows(of: ceo.chat.entries)) { item in
                    switch item {
                    case .entry(let entry):
                        markedRow(entry)
                    case .handled(let run):
                        FoldedRun(entries: run, unfolded: unfolded, listsAll: listed.contains(run[0].id),
                                  listAll: { listed.insert(run[0].id) }, open: { unfolded.insert($0) }, message: markedRow)
                    }
                }
                ForEach(Array(ceo.queued.enumerated()), id: \.offset) { YourMessage(message: $0.element).opacity(0.6) }
                if ceo.thinking { ThinkingRow() }
            }
            .padding(14)
            .id(Self.whole)
        }
        // One you deal with here stays as it is until you leave, so it doesn't fold under your mouse.
        .onChange(of: Set(ceo.chat.entries.filter { $0.news?.isHandled == true }.map(\.id))) { before, now in
            if window.looking { unfolded.formUnion(now.subtracting(before)) }
        }
        .onChange(of: window.looking) { _, looking in
            if !looking { (unfolded, listed) = ([], []) }
        }
        // Stays at the end while that grows, but not when you have scrolled up.
        .defaultScrollAnchor(.bottom)
        // What you send is what you want to see, wherever you were.
        .onChange(of: ceo.sent) { proxy.scrollTo(Self.whole, anchor: .bottom) }
        .onScrollGeometryChange(for: Extent.self) {
            Extent(isAtEnd: $0.contentSize.height - $0.visibleRect.maxY < 8, content: $0.contentSize.height, visible: $0.containerSize.height)
        } action: { before, now in
            isAtEnd = now.isAtEnd
            if now.isAtEnd { newestSeen = ceo.chat.entries.last?.id }
            // Something in the chat got its height late.
            if before.isAtEnd, !now.isAtEnd, before.content != now.content { proxy.scrollTo(Self.whole, anchor: .bottom) }
            // The text box grew over the last message. SwiftUI still says that it's at the end then, and only
            // moves it once that's over.
            if before.isAtEnd, before.visible != now.visible { DispatchQueue.main.async { proxy.scrollTo(Self.whole, anchor: .bottom) } }
        }
        .onChange(of: ceo.chat.entries.last?.id, initial: true) { _, newest in if isAtEnd { newestSeen = newest } }
        .frame(maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            // Only when there's something you haven't seen: scrolling up to read is no reason for a button.
            if !isAtEnd, ceo.chat.entries.last?.id != newestSeen {
                JumpButton { withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(Self.whole, anchor: .bottom) } }.padding(.bottom, 10)
            }
        }
    }

    private func markedRow(_ entry: CEO.Entry) -> some View {
        row(entry).background(RoundedRectangle(cornerRadius: 11).fill(Color.accentColor.opacity(marked == entry.id ? 0.22 : 0)).padding(-5))
    }

    @ViewBuilder private func row(_ entry: CEO.Entry) -> some View {
        if let handover = entry.handover {
            HandoverLine(entry: entry.id, handover: handover, ledger: ceo.ledger, handOver: { ceo.handOver(entry.id) }, takeBack: { ceo.takeBack(handover.thread) })
        } else if let answered = entry.answered {
            OwnAnswerCard(answer: answered, at: entry.at)
        } else if entry.unprompted == true, case .reply(let text) = entry.content {
            CEOMessage(news: entry.news ?? CEONews(parts: [.init(text: text, about: [])]), at: entry.at, isNew: ceo.isUnread(entry),
                       answers: ceo.answers, open: { ceo.open($0) }, quote: quote, fold: { unfolded.remove(entry.id) })
        } else {
            EntryView(entry: entry, quote: quote)
        }
    }

    /// T3 Code starts at Auto, and doesn't let the CEO message a thread that may do more than the CEO.
    private static let accessHint = "Choose Full access there if your agents run with full access."

    @ViewBuilder private var connection: some View {
        switch ceo.connection {
        case .needed:
            ConnectionBox(title: "Connect the CEO to T3 Code", text: "T3 Code asks you to approve \(ceo.provider.name) in your browser. \(Self.accessHint)") {
                Button("Connect") { ceo.connect() }.buttonStyle(.borderedProminent)
            }
        case .connecting:
            ConnectionBox(title: "Approve the CEO in your browser", text: Self.accessHint, waiting: true) {
                Button("Open Again") { ceo.openApprovalAgain() }
                Button("Cancel") { ceo.cancelConnecting() }
            }
        case .unreachable:
            ConnectionBox(title: "T3 Code isn't answering", text: "The CEO works through T3 Code, so it has to be running.") {
                Button("Try Again") { ceo.checkConnection() }
            }
        case .unknown, .ready:
            EmptyView()
        }
    }

    private func notice(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let open = ceo.open { OpenChatLabel(open: open) { ceo.leaveOutOpenChat() } }
            ForEach(ceo.quotes, id: \.self) { quote in
                HStack(alignment: .top, spacing: 6) {
                    QuoteView(text: quote, lines: 3)
                    RemoveButton(label: "Remove the quote") { ceo.removeQuote(quote) }
                }
            }
            if !ceo.images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ceo.images, id: \.self) { file in
                            Thumbnail(file: file, among: ceo.images, height: 64)
                                .overlay(alignment: .topTrailing) { RemoveButton(label: "Remove the image") { ceo.removeImage(file) }.padding(3) }
                        }
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                Button(action: pickImages) {
                    Image(systemName: "photo.badge.plus").font(.system(size: 15)).foregroundStyle(.secondary).frame(width: 22, height: 30)
                }
                .buttonStyle(.plain)
                .help("Add an image. You can also paste one or drag it here.")
                .accessibilityLabel("Add an image")
                field
                Button { ceo.send() } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 22))
                        .foregroundStyle(ceo.canSend ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .disabled(!ceo.canSend)
                .padding(.bottom, 3)
                .help("Send (Return). Shift-Return adds a line.")
                .accessibilityLabel("Send")
            }
        }
        .padding(12)
        .background(ImagePaste { ceo.add($0) })
    }

    private var field: some View {
        MessageField(text: $ceo.draft, focus: focus) { ceo.send() }
            .overlay(alignment: .topLeading) {
                if ceo.draft.isEmpty {
                    Text("Message the CEO").font(.system(size: 13)).foregroundStyle(.secondary)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.05)))
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.12)))
    }

    private func pickImages() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard let window = NSApp.keyWindow else { return }
        panel.beginSheetModal(for: window) { answer in
            if answer == .OK { ceo.add(panel.urls.compactMap { try? Data(contentsOf: $0) }) }
        }
    }
}

/// Goes to the end of the chat, when something new came in while you were reading further up.
private struct JumpButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Jump to latest", systemImage: "arrow.down")
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(CEO.color.opacity(0.6)))
                .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The chat that goes along with your message.
private struct OpenChatLabel: View {
    let open: OpenChat
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "eye").font(.system(size: 10.5))
            Text(open.place == .prbar ? "Open here:" : "Last viewed in T3 Code:").foregroundStyle(.tertiary).fixedSize()
            Text(open.title).lineLimit(1).truncationMode(.tail)
                        Button(action: remove) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help("Don't tell the CEO which chat you have open")
                .accessibilityLabel("Don't send the open chat")
        }
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .help("\(open.title)\n\nThe CEO is told about it, so you can write \"this one\"")
    }
}

/// The pictures in what was dropped on the chat; empty when there are none.
func droppedImages(_ providers: [NSItemProvider]) async -> [Data] {
    var images: [Data] = []
    for provider in providers {
        // A file from Finder first: its own bytes, not a picture of its icon.
        let file: URL? = await withCheckedContinuation { done in
            guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { return done.resume(returning: nil) }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
        }
        if let file, let data = try? Data(contentsOf: file) {
            images.append(data)
            continue
        }
        let data: Data? = await withCheckedContinuation { done in
            guard provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else { return done.resume(returning: nil) }
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in done.resume(returning: data) }
        }
        if let data { images.append(data) }
    }
    return images
}

/// Takes ⌘V when there's an image to paste; text fields only take text.
private struct ImagePaste: NSViewRepresentable {
    let paste: ([Data]) -> Void

    final class KeyView: NSView {
        var paste: ([Data]) -> Void = { _ in }
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === self.window, event.charactersIgnoringModifiers == "v",
                      event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
                      let images = CEOImages.images(on: .general) else { return event }
                self.paste(images)
                return nil
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }

    func makeNSView(context: Context) -> KeyView { KeyView() }

    func updateNSView(_ view: KeyView, context: Context) { view.paste = paste }
}

private struct RemoveButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill").font(.system(size: 14)).symbolRenderingMode(.palette)
                .foregroundStyle(.white, Color.black.opacity(0.55))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Your message: what you quoted, the images, and your text.
private struct YourMessage: View {
    let message: CEO.Message

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let open = message.open {
                Label(open.title, systemImage: "eye").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            ForEach(message.quotes, id: \.self) { QuoteView(text: $0, lines: 6).fixedSize(horizontal: false, vertical: true) }
            ForEach(message.images, id: \.self) { Thumbnail(file: $0, among: message.images, height: 130) }
            if !message.text.isEmpty { Text(message.text).textSelection(.enabled) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 11).fill(Color.accentColor.opacity(0.18)))
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 36)
        .font(.system(size: 13))
    }
}

/// What the CEO needs before it can reach your agents.
private struct ConnectionBox<Buttons: View>: View {
    let title: String
    let text: String
    var waiting = false
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                if waiting { ProgressView().controlSize(.small) }
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) { buttons }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.1)))
        .padding(.horizontal, 12)
    }
}

/// Something the CEO wrote to you on its own. It stands out from its answers, so you see who began, until
/// everything in it has been dealt with.
struct CEOMessage: View {
    let news: CEONews
    let at: Date?
    let isNew: Bool
    @ObservedObject var answers: Answers
    /// Opens an agent's chat, by the agent's id.
    let open: (String) -> Void
    let quote: (String) -> Void
    /// Back to one line, once it has been dealt with.
    var fold: () -> Void = {}

    /// How many answers and other things it still needs from you.
    private var left: Int {
        news.parts.filter { $0.outcome == nil }.reduce(0) { $0 + ($1.questions.map(answers.left) ?? 1) }
    }

    private var handled: Bool { news.isHandled }
    private var tint: Color { handled ? .secondary : CEO.color }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "bubble.left.fill").font(.system(size: 11)).foregroundStyle(tint)
                Text("The CEO wrote to you").font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
                if let at { Text("\(relativeTime(at)) ago").font(.system(size: 11)).foregroundStyle(.secondary) }
                Spacer(minLength: 0)
                if handled, news.parts.count == 1, let outcome = news.parts[0].outcome {
                    OutcomeLabel(outcome: outcome)
                } else if left > 1 || isNew && left > 0 {
                    Text(left > 1 ? "\(left) left" : "New")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(CEO.color))
                }
                if handled {
                    Button(action: fold) { Image(systemName: "chevron.up").font(.system(size: 10, weight: .semibold)).frame(width: 18, height: 18).contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Show as one line").accessibilityLabel("Show as one line")
                }
            }
            ForEach(Array(news.parts.enumerated()), id: \.offset) { i, part in
                if i > 0 { Divider().padding(.vertical, 5) }
                PartView(part: part, isOnly: news.parts.count == 1, answers: answers, open: open, quote: quote)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 11).fill(handled ? Color.primary.opacity(0.04) : CEO.color.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(handled ? Color.primary.opacity(0.1) : CEO.color.opacity(isNew ? 0.7 : 0.25)))
    }
}

/// What the CEO wrote about one agent, and what you can answer it.
private struct PartView: View {
    let part: CEONews.Part
    let isOnly: Bool
    @ObservedObject var answers: Answers
    let open: (String) -> Void
    let quote: (String) -> Void

    var body: some View {
        // Those the text doesn't have a badge for itself.
        let unnamed = part.about.filter { !Threads.links(part.text, to: $0.threadID) }
        VStack(alignment: .leading, spacing: 6) {
            if !isOnly || part.questions != nil || part.outcome == nil, !unnamed.isEmpty || !isOnly && part.outcome != nil {
                HStack(spacing: 6) {
                    ForEach(unnamed, id: \.agent) { ThreadBadge(id: $0.threadID, title: $0.title) }
                    Spacer(minLength: 4)
                    if !isOnly, let outcome = part.outcome { OutcomeLabel(outcome: outcome).fixedSize() }
                }
            }
            if !part.text.isEmpty { MessageText(text: part.text, quote: quote).opacity(part.outcome == nil ? 1 : 0.55) }
            if part.outcome == nil {
                ForEach(part.about, id: \.agent) { about in
                    ChatProof(thread: about.threadID, asksForYes: CEORules.isYours(([part.text] + (part.questions?.questions.map(\.text) ?? [])).joined(separator: "\n")))
                }
            }
            if let set = part.questions, part.outcome == nil || answers.draft(set).status != .open {
                QuestionPanel(set: set, answers: answers, showsOutcome: part.outcome == nil).padding(.top, 2)
            }
            if part.needsPermission == true, part.outcome == nil, let agent = part.about.first?.agent {
                Button("Open in T3 Code") { open(agent) }.controlSize(.small).padding(.top, 2)
            }
        }
    }
}

/// How something the CEO wrote about was dealt with.
private struct OutcomeLabel: View {
    let outcome: CEONews.Outcome

    var body: some View {
        Label(outcome.label, systemImage: outcome == .denied ? "xmark.circle.fill" : "checkmark.circle.fill")
            .font(.system(size: 11.5, weight: .semibold))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(outcome == .denied ? Color.secondary : .green)
    }
}

/// Your own instructions for the CEO, with PRBar's to read underneath.
private struct InstructionsEditor: View {
    @ObservedObject var ceo: CEO
    let close: () -> Void
    @State private var text: String
    @State private var showsStandard = false
    @FocusState private var writing: Bool

    init(ceo: CEO, close: @escaping () -> Void) {
        self.ceo = ceo
        self.close = close
        _text = State(initialValue: ceo.instructions)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your instructions").font(.system(size: 14, weight: .semibold))
            Text("Tell the CEO how to work for you. This goes on top of PRBar's own instructions and wins where they differ. It counts from your next message.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .focused($writing)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.12)))
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("For example: Answer in Danish. Only write to me about budget-app.")
                            .font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .allowsHitTesting(false)
                    }
                }
                .frame(minHeight: 110)
            DisclosureGroup("PRBar's own instructions", isExpanded: $showsStandard) {
                ScrollView {
                    Text(markdown(CEOInstructions.standard))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                }
                .frame(maxHeight: 320)
            }
            .font(.system(size: 12))
            HStack {
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Save") {
                    ceo.saveInstructions(text)
                    close()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(text == ceo.instructions)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { writing = true }
    }
}

/// "Thinking" under the latest message, drawn like T3 Code's: muted, with a light band moving across it.
private struct ThinkingRow: View {
    private static let band: CGFloat = 72
    private static let period: TimeInterval = 2.2

    @ObservedObject private var window = AgentsWindowVisibility.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        label.foregroundStyle(.secondary)
            .overlay {
                if !reduceMotion {
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: !window.visible)) { context in
                        let progress = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.period) / Self.period
                        label.foregroundStyle(.primary).mask {
                            GeometryReader { geometry in
                                LinearGradient(colors: [.clear, .black, .clear], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: Self.band)
                                    .offset(x: -Self.band + progress * (geometry.size.width + Self.band))
                            }
                        }
                    }
                    .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 24)
    }

    private var label: some View {
        HStack(spacing: 8) {
            Image(systemName: "brain").font(.system(size: 14)).frame(width: 16, height: 16)
            Text("Thinking").font(.system(size: 14))
        }
    }
}

private struct EntryView: View {
    let entry: CEO.Entry
    let quote: (String) -> Void

    var body: some View {
        switch entry.content {
        case .you(let text):
            YourMessage(message: CEO.Message(text: text, quotes: entry.quotes ?? [], images: entry.images ?? [], open: entry.open))
        case .reply(let text):
            MessageText(text: text, quote: quote)
            ForEach(entry.proofs ?? [], id: \.self) { ChatProof(thread: $0) }
        case .action(let action):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: action.failed ? "exclamationmark.triangle" : symbol(action.kind))
                    .foregroundStyle(action.failed ? .orange : .secondary)
                    .frame(width: 14)
                Text(action.failed ? "\(action.label), but it failed" : action.label).foregroundStyle(.secondary)
                Text(action.target).fontWeight(.medium).lineLimit(1)
            }
            .font(.system(size: 12))
            .accessibilityElement(children: .combine)
        case .failure(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.orange)
        }
    }

    private func symbol(_ kind: CEO.Action.Kind) -> String {
        switch kind {
        case .sent: return "arrow.turn.up.right"
        case .started: return "plus"
        case .stopped: return "stop.fill"
        case .answered: return "checkmark"
        }
    }
}

/// Bold, code and links in a chat message, with its line breaks and lists as they were written.
func markdown(_ text: String) -> AttributedString {
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                          failurePolicy: .returnPartiallyParsedIfPossible)
    return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
}
