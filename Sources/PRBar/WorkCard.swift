import PRBarCore
import SwiftUI

/// An agent as the work it's doing: its latest screenshot, or its last words when it has none.
struct WorkCard: View {
    let linked: Store.LinkedAgent
    let summary: T3Work.Summary
    /// The before and after of its work, once it stopped working on it.
    var slots: [ProofStore.Slot] = []
    let startedByCEO: Bool
    let ceoInCharge: Bool
    /// It's being settled, or just was.
    var settling: Settler.Entry? = nil
    /// Nil for an agent T3 Code doesn't run.
    var settle: (() -> Void)? = nil
    var undo: () -> Void = {}
    let view: () -> Void
    @State private var hovered = false

    private var agent: Agent { linked.agent }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: view) {
                VStack(alignment: .leading, spacing: 0) {
                    heading.padding(.horizontal, 12).padding(.top, 10).padding(.bottom, slots.isEmpty ? 9 : 0)
                    if slots.isEmpty { preview }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("View the work of \(agent.name)")
            // There are buttons in it, so it takes clicks itself.
            if !slots.isEmpty { ProofPanel(slots: slots, open: view) }
        }
        // Always there when it isn't working; otherwise when you point at the card.
        .overlay(alignment: .topTrailing) {
            if showsSettle, let settle { SettleButton(title: agent.name, action: settle).padding(.top, 9).padding(.trailing, 12) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(isLeaving ? 0.35 : 1)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(border, lineWidth: hovered ? 1.5 : 1))
        .contentShape(Rectangle())
        .disabled(isLeaving)
        .overlay { if let settling { SettleStatus(entry: settling, undo: undo).padding(14) } }
        .onHover { hovered = $0 }
        .help(agent.name)
    }

    /// Which agent it is, with what you have to do about it.
    private var heading: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                Circle().fill(Indicator(agent).color).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(agent.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                if let project = agent.projectTitle {
                    Text(project).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 130, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false).help(project)
                }
                Spacer(minLength: 4)
                if let waiting = summary.waiting {
                    Text(waiting)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Indicator.needsYou.color))
                        .fixedSize()
                }
            }
            // As tall as the Settle button, so pointing at the card doesn't move anything.
            .frame(height: 22)
            .padding(.trailing, showsSettle ? 82 : 0)
            AgentFacts(linked: linked, startedByCEO: startedByCEO, ceoInCharge: ceoInCharge, isOnCard: true).padding(.leading, 15)
            AgentRequest(agent: agent, summary: summary).padding(.leading, 15).padding(.top, 2)
        }
    }

    private var showsSettle: Bool { settle != nil && settling == nil && (hovered || isIdle) }

    private var isIdle: Bool { agent.state == .idle && agent.runningSubagents == 0 }

    /// Settled, or about to be. One that T3 Code refused stays as it is.
    private var isLeaving: Bool {
        switch settling?.state {
        case .settling, .settled, .undoing: true
        case .refused, nil: false
        }
    }

    private var border: Color {
        if hovered { return .accentColor }
        return agent.state == .needsYou ? Indicator.needsYou.color.opacity(0.7) : Color.primary.opacity(0.1)
    }

    /// As high as a picture of a screen or a browser is at the width of a card.
    private static let shotHeight: CGFloat = 300

    @ViewBuilder private var preview: some View {
        if let shot = summary.shots.first {
            ShotImage(shot: shot, pixels: 1600)
                .padding([.horizontal, .bottom], 8)
                .frame(maxWidth: .infinity)
                .frame(height: Self.shotHeight)
                .overlay(alignment: .bottomTrailing) {
                    Text("\(relativeTime(shot.at)) ago")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.regularMaterial, in: Capsule())
                        .padding(14)
                }
        } else if agent.state == .idle, agent.runningSubagents == 0, let latest = summary.latest {
            // Its last words are what it has to tell you.
            MessageText(text: latest)
                .allowsHitTesting(false)
                .padding(.horizontal, 12).padding(.leading, 15).padding(.bottom, 12)
                .frame(maxHeight: 210, alignment: .top)
                .fixedSize(horizontal: false, vertical: true)
                .clipped()
                .mask(alignment: .bottom) { FadingEnd(height: 210) }
        } else {
            // While it works, its words only say what it's doing right now.
            Text(markdown(Self.opening(of: summary.latest) ?? "No screenshot or message yet"))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.leading, 15).padding(.bottom, 11)
        }
    }

    /// The first paragraph with words in it, without the marks of a heading or a list.
    static func opening(of message: String?) -> String? {
        message?.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#>- ").union(.whitespaces)) }
            .first { $0.contains(where: \.isLetter) && !$0.hasPrefix("```") }
    }
}

/// Lets text that goes on below fade out, and leaves text that fits alone.
private struct FadingEnd: View {
    let height: CGFloat

    var body: some View {
        GeometryReader { space in
            LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.78),
                                   .init(color: space.size.height < height - 1 ? .black : .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
    }
}

/// "shop · #418 · Working · 2 subagents", and the PR's problems.
private struct AgentFacts: View {
    let linked: Store.LinkedAgent
    var startedByCEO = false
    var ceoInCharge = false
    /// Off where everything it waits for is listed below.
    var showsWait = true
    /// A card has the project next to the name, and its list and dot already say that it works or needs you.
    var isOnCard = false

    var body: some View {
        let project = isOnCard ? nil : linked.agent.projectTitle, tags = linked.pr.map(problemTags) ?? []
        // On a card there's often nothing to add, and then it takes no room.
        if project != nil || facts != nil || !tags.isEmpty || !isOnCard {
            HStack(spacing: 7) {
                HStack(spacing: 0) {
                    if let project {
                        // Shortened first when there's little room.
                        Text(project).fontWeight(.medium).truncationMode(.tail).frame(minWidth: 24, alignment: .leading).help(project)
                        if facts != nil { Text(" · ").fixedSize() }
                    }
                    if let facts { facts.layoutPriority(1) } else if project == nil, !isOnCard { Text("T3 Code") }
                }
                .foregroundStyle(.secondary)
                ForEach(tags, id: \.self) { TagLabel(tag: $0).layoutPriority(1) }
            }
            .font(.system(size: 12.5))
            .lineLimit(1)
        }
    }

    private var facts: Text? {
        let agent = linked.agent
        let state: Text? = switch agent.state {
        case _ where agent.isWaiting && !showsWait: nil
        case .needsYou where isOnCard, .working where isOnCard && agent.waitingLabel == nil: nil
        case .needsYou: Text("Needs you").foregroundStyle(Indicator.needsYou.color)
        case _ where agent.waitingLabel != nil: Text(agent.waitingLabel ?? "").fontWeight(.medium).foregroundStyle(Indicator.watching.color)
        case .working: Text("Working")
        case .watching: Text("Watching")
        case .idle: Text(ending.map { "\($0) \(relativeTime(agent.lastActivity)) ago" } ?? "Idle \(relativeTime(agent.lastActivity))")
        }
        let subagents = agent.runningSubagents
        let parts = [linked.pr.map { Text(verbatim: "#\($0.number)") }, state,
                     subagents > 0 ? Text("\(subagents) subagent\(subagents == 1 ? "" : "s")") : nil,
                     ceoInCharge ? Text("CEO in charge").fontWeight(.medium).foregroundStyle(CEO.color) : startedByCEO ? Text("Started by the CEO") : nil].compactMap { $0 }
        return parts.first.map { parts.dropFirst().reduce($0) { Text("\($0) · \($1)") } }
    }

    private var ending: String? {
        switch linked.agent.ending {
        case .done: "Done"
        case .failed: "Failed"
        case .stopped: "Stopped"
        case nil: nil
        }
    }
}

extension T3Work.Summary {
    /// "4 questions", for an agent that waits for you.
    var waiting: String? {
        let count = questions.reduce(0) { $0 + $1.questions.count }
        if count > 0 { return "\(count) question\(count == 1 ? "" : "s")" }
        return needsPermission ? "Permission" : nil
    }
}

/// On a card: the first thing an agent asks, and how to answer it.
private struct AgentRequest: View {
    let agent: Agent
    let summary: T3Work.Summary

    var body: some View {
        if let question = summary.questions.first?.questions.first {
            Text(markdown(question.text)).lineLimit(2).modifier(Request())
        } else if summary.needsPermission {
            Text("Wants your permission, which you give in T3 Code").modifier(Request())
        } else if agent.state == .needsYou, agent.kind != .t3 {
            Text("Waits for you in \(agent.source). It can't be answered from here.").modifier(Request())
        }
    }

    private struct Request: ViewModifier {
        func body(content: Content) -> some View {
            content.font(.system(size: 13.5)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// In an agent's large view: everything it waits for or watches, with the pull requests to click on.
private struct WaitList: View {
    let waits: [AgentWait]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(waits.enumerated()), id: \.offset) { _, wait in
                if let pr = wait.pr {
                    Button { Browser.open(pr.url, activate: true) } label: {
                        HStack(spacing: 6) {
                            Text(wait.label).fontWeight(.medium).foregroundStyle(Indicator.watching.color).fixedSize()
                            if let title = pr.title { Text(title).foregroundStyle(.secondary).truncationMode(.tail) }
                            if pr.isReady { TagLabel(tag: Tag(text: "Ready to merge", color: .green)).fixedSize() }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open #\(pr.number) on GitHub")
                } else {
                    Text(wait.label).fontWeight(.medium).foregroundStyle(Indicator.watching.color)
                }
            }
        }
        .font(.system(size: 12.5))
        .lineLimit(1)
    }
}

/// One agent's recent screenshots, large, with its last words. ← and → go through them.
struct WorkViewer: View {
    let linked: Store.LinkedAgent
    let summary: T3Work.Summary
    var slots: [ProofStore.Slot] = []
    @ObservedObject var answers: Answers
    @ObservedObject var ledger: Ledger
    let isInChat: (String) -> Bool
    /// Scrolls the chat to a message.
    let showInChat: (String) -> Void
    let takeBack: () -> Void
    /// Nil for an agent T3 Code doesn't run.
    var settle: (() -> Void)? = nil
    /// Called with the screenshot in front of you, when it opens and whenever that changes.
    let showing: (T3Work.Shot?) -> Void
    let close: () -> Void
    /// The screenshot picked from the strip; the newest until then, also when a newer one comes in.
    @State private var picked: String?
    /// The questions that were open since you opened this, so you see how the last one was answered.
    @State private var asked: [QuestionSet] = []
    /// Its screenshots, instead of the before and after of its work.
    @State private var showsShots = false
    /// The decision you're correcting.
    @State private var correcting: String?

    private var thread: String { String(linked.id.dropFirst(3)) }
    private var charge: Charge? { linked.id.hasPrefix("t3:") ? ledger.charge(of: thread) : nil }
    private var hasDecisions: Bool { linked.id.hasPrefix("t3:") && !ledger.decisions(in: thread).isEmpty }

    private var showsProof: Bool { !slots.isEmpty && !showsShots }
    private var shot: T3Work.Shot? { summary.shots.first { $0.id == picked } ?? summary.shots.first }

    /// The screenshot `step` places to the right of `picked` in the strip, stopping at the ends. Nil is the
    /// newest, so going back to it follows new ones again.
    static func move(from picked: String?, by step: Int, in shots: [T3Work.Shot]) -> String? {
        let current = shots.firstIndex { $0.id == picked } ?? 0
        let next = min(max(current + step, 0), max(shots.count - 1, 0))
        return next == 0 ? nil : shots[next].id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(linked.agent.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    AgentFacts(linked: linked, showsWait: false)
                    if linked.agent.isWaiting { WaitList(waits: linked.agent.waits).padding(.top, 3) }
                }
                Spacer()
                if let settle { Button("Settle", systemImage: "checkmark", action: settle).help("Settle thread") }
                Button("Open Chat") { ChatOpener.open(linked.agent) }.help(ChatOpener.destination(for: linked.agent))
                Button("Close", action: close).keyboardShortcut(correcting == nil ? .cancelAction : nil)
            }
            if let charge { ChargeStrip(charge: charge, takeBack: takeBack) }
            if hasDecisions {
                DecisionList(thread: thread, ledger: ledger, isInChat: isInChat, show: showInChat, editing: $correcting)
                    .frame(maxHeight: showsProof ? 150 : shot == nil ? 380 : 230, alignment: .top)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !slots.isEmpty, shot != nil {
                Picker("Show", selection: $showsShots) {
                    Text("Before and After").tag(false)
                    Text("Screenshots").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            HStack(alignment: .top, spacing: 16) {
                if showsProof {
                    ProofDetails(slots: slots)
                } else if let shot {
                    Button { ImageViewer.shared.show(URL(fileURLWithPath: shot.path), among: summary.shots.map { URL(fileURLWithPath: $0.path) }) } label: {
                        ShotImage(shot: shot, pixels: 2400).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu { ImageMenu(file: URL(fileURLWithPath: shot.path)) }
                    .help("See it larger")
                }
                if needsAnswer { requests.frame(maxWidth: shot == nil && !showsProof ? 520 : 340) }
            }
            .frame(maxHeight: shot == nil && !showsProof && !needsAnswer ? 0 : .infinity)
            if let latest = summary.latest {
                ScrollView {
                    MessageText(text: latest)
                }
                .frame(maxHeight: showsProof ? 120 : shot == nil ? .infinity : 190)
                .fixedSize(horizontal: false, vertical: showsProof || shot != nil)
            }
            if summary.shots.count > 1, !showsProof { strip }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: summary.questions, initial: true) { _, open in
            asked = asked.filter { set in answers.draft(set).status != .open && !open.contains { $0.id == set.id } }.suffix(1) + open
        }
        .onChange(of: shot, initial: true) { _, shot in showing(shot) }
        .background(ArrowKeys { picked = Self.move(from: picked, by: $0, in: summary.shots) })
    }

    private var needsAnswer: Bool { !asked.isEmpty || summary.needsPermission || linked.agent.state == .needsYou && linked.agent.kind != .t3 }

    /// What the agent wants from you, next to its screenshot.
    private var requests: some View {
        ViewThatFits(in: .vertical) {
            requestList
            ScrollView { requestList }
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Indicator.needsYou.color.opacity(0.6)))
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var requestList: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(asked) { QuestionPanel(set: $0, answers: answers) }
            if summary.needsPermission {
                Text("It wants your permission for something, which you give in T3 Code.").font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                Button("Open in T3 Code") { ChatOpener.open(linked.agent) }.buttonStyle(.borderedProminent)
            } else if asked.isEmpty {
                Text("It waits for you in \(linked.agent.source). PRBar can only answer agents in T3 Code.").font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                Button("Open Chat") { ChatOpener.open(linked.agent) }.buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var strip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) { thumbnails }
                .onChange(of: shot?.id) { _, id in
                    if let id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) } }
                }
        }
    }

    private var thumbnails: some View {
        HStack(spacing: 8) {
            ForEach(summary.shots) { candidate in
                let selected = candidate.id == shot?.id
                Button { picked = candidate.id } label: {
                    ShotImage(shot: candidate, pixels: 240)
                        .frame(width: 96, height: 64)
                        .background(Color.primary.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: selected ? 2 : 1))
                }
                .buttonStyle(.plain)
                .help("\(relativeTime(candidate.at)) ago")
                .accessibilityLabel("Screenshot from \(relativeTime(candidate.at)) ago")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

/// Calls `move` with -1 for ← and 1 for → while it's in a window. The keys stay with a text field you're
/// typing in, so it takes the cursor out of the CEO's when it appears.
private struct ArrowKeys: NSViewRepresentable {
    let move: (Int) -> Void

    final class KeyView: NSView {
        var move: (Int) -> Void = { _ in }
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard let window else { return }
            window.makeFirstResponder(nil)
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === self.window, !ImageViewer.shared.isShown,
                      event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
                      (event.window?.firstResponder as? NSTextView)?.isEditable != true else { return event }
                switch event.keyCode {
                case 123: self.move(-1)
                case 124: self.move(1)
                default: return event
                }
                return nil
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }

    func makeNSView(context: Context) -> KeyView { KeyView() }

    func updateNSView(_ view: KeyView, context: Context) { view.move = move }
}

/// A screenshot fitted into the space it gets.
struct ShotImage: View {
    let shot: T3Work.Shot
    let pixels: Int
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image = image ?? ShotImages.cached(shot, pixels: pixels) {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else if failed {
                Image(systemName: "photo").foregroundStyle(.tertiary)
            } else {
                Color.clear
            }
        }
        // The last picture stays until the next one is ready, so the card doesn't blink.
        .task(id: shot.id) {
            let loaded = await ShotImages.load(shot, pixels: pixels)
            guard !Task.isCancelled else { return }
            image = loaded
            failed = loaded == nil
        }
    }
}
