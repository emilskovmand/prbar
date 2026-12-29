import PRBarCore
import SwiftUI

/// "18:46", with the day in front of it when that isn't today.
func shortTime(_ date: Date) -> String {
    let time = date.formatted(date: .omitted, time: .shortened)
    return Calendar.current.isDateInToday(date) ? time : "\(date.formatted(.dateTime.day().month(.abbreviated))) \(time)"
}

// MARK: In the chat

/// Says that the CEO is in charge of a thread, or asks whether it should be.
struct HandoverLine: View {
    let entry: String
    let handover: CEO.Handover
    @ObservedObject var ledger: Ledger
    let handOver: () -> Void
    let takeBack: () -> Void

    private var isActive: Bool { ledger.charge(of: handover.thread)?.entry == entry }

    var body: some View {
        let badge = ThreadBadge(id: handover.thread, title: handover.title)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) { label; badge; button }
            VStack(alignment: .leading, spacing: 5) {
                label
                HStack(spacing: 7) { badge; button }.padding(.leading, 19)
            }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(.secondary)
    }

    private var label: some View {
        HStack(spacing: 6) {
            Image(systemName: isActive ? "flag.fill" : "flag").foregroundStyle(isActive ? AnyShapeStyle(CEO.color) : AnyShapeStyle(.secondary)).frame(width: 13)
            Text(handover.isOffer ? "Put the CEO in charge of" : isActive ? "The CEO is in charge of" : "The CEO was in charge of").fixedSize()
        }
    }

    @ViewBuilder private var button: some View {
        if handover.isOffer {
            Button("Hand Over", action: handOver).controlSize(.small)
        } else if isActive {
            Button("Take back", action: takeBack).buttonStyle(.link).fixedSize()
        }
    }
}

/// What the CEO answered an agent itself.
struct OwnAnswerCard: View {
    let answer: CEO.OwnAnswer
    let at: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "flag.fill").font(.system(size: 11)).foregroundStyle(CEO.color)
                Text("The CEO answered for you").font(.system(size: 12, weight: .semibold)).foregroundStyle(CEO.color)
                if let at {
                    // Nothing else about the card changes, so the time has to keep itself up to date.
                    TimelineView(.periodic(from: .now, by: 10)) { _ in Text("\(relativeTime(at)) ago") }.font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            ThreadBadge(id: answer.thread, title: answer.title)
            ForEach(Array(answer.items.enumerated()), id: \.offset) { i, item in
                if i > 0 { Divider().padding(.vertical, 2) }
                VStack(alignment: .leading, spacing: 4) {
                    if let asked = item.asked { line("Asked:", Text(markdown(Threads.withoutLinks(asked)))) }
                    line(item.asked == nil ? "Told it:" : "Answered:", Text(markdown(Threads.withoutLinks(item.said))).fontWeight(.semibold))
                    if let why = item.why { line("Why:", Text(markdown(Threads.withoutLinks(why)))) }
                }
            }
        }
        .font(.system(size: 13))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 11).fill(CEO.color.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(CEO.color.opacity(0.25)))
    }

    private func line(_ label: String, _ text: Text) -> some View {
        Text("\(Text(label).foregroundStyle(.secondary)) \(text)").fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: In a thread's large view

/// Says since when the CEO is in charge, and takes the thread back.
struct ChargeStrip: View {
    let charge: Charge
    let takeBack: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "flag.fill").foregroundStyle(CEO.color)
            Text("\(Text("The CEO is in charge").fontWeight(.semibold)) \(Text("since \(shortTime(charge.since)) · \(state)").foregroundStyle(.secondary))")
                .lineLimit(2)
            Spacer(minLength: 8)
            Button("Take Back", action: takeBack).controlSize(.small)
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(CEO.color.opacity(0.12)))
    }

    private var state: String {
        if charge.isUsedUp { return "it answered \(Charge.limit) times in a row, and waits until you write about it" }
        return "answers up to \(Charge.limit) times in a row without you"
    }
}

/// What was decided in a thread, newest first. It folds up to one line.
struct DecisionList: View {
    let thread: String
    @ObservedObject var ledger: Ledger
    /// Whether the chat still has a message.
    let isInChat: (String) -> Bool
    let show: (String) -> Void
    /// While you correct one, Esc leaves that instead of closing the view.
    @Binding var editing: String?
    var folds = true
    @AppStorage("decisions.folded") private var folded = false

    var body: some View {
        let decisions = ledger.decisions(in: thread)
        if !decisions.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Button { if folds { folded.toggle() } } label: {
                    HStack(spacing: 6) {
                        if folds { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(folded ? 0 : 90)).foregroundStyle(.secondary) }
                        Text("Decisions").font(.system(size: 13, weight: .semibold))
                        Text(verbatim: "\(decisions.filter { $0.replaced == nil }.count)").font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                        if folds, folded, let latest = decisions.first(where: { $0.replaced == nil }) {
                            Text(latest.what).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(folds ? (folded ? "Shows the decisions" : "Folds the decisions") : "")
                if !folds || !folded {
                    ViewThatFits(in: .vertical) {
                        rows(decisions)
                        ScrollView { rows(decisions) }
                    }
                    .padding(.top, 6)
                }
            }
        }
    }

    private func rows(_ decisions: [Decision]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(decisions.enumerated()), id: \.element.id) { i, decision in
                if i > 0 { Divider() }
                DecisionRow(decision: decision, isEditing: editing == decision.id,
                            show: decision.entry.flatMap { entry in isInChat(entry) ? { show(entry) } : nil },
                            edit: { editing = $0 ? decision.id : nil }, correct: { ledger.correct(decision.id, to: $0) }, remove: { ledger.remove(decision.id) })
                    .padding(.vertical, 8)
            }
        }
    }
}

private struct DecisionRow: View {
    let decision: Decision
    let isEditing: Bool
    /// Nil when the message isn't in the chat any more, or never was.
    let show: (() -> Void)?
    let edit: (Bool) -> Void
    let correct: (String) -> Void
    let remove: () -> Void
    @State private var text = ""
    @FocusState private var writing: Bool
    @ObservedObject private var names = PullRequestNames.shared

    private var isReplaced: Bool { decision.replaced != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                WhoTag(by: decision.by)
                Text("\(shortTime(decision.at))\(decision.addedAfterwards == true ? " · added afterwards" : "")").foregroundStyle(.secondary)
                if let replaced = decision.replaced {
                    Text("Replaced \(shortTime(replaced.at))").foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                Spacer(minLength: 6)
                if let show { Button("Show in chat", action: show).buttonStyle(.link).fixedSize() }
                Menu {
                    Button("Correct…") { edit(true) }
                    Button("Remove", role: .destructive, action: remove)
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Correct or remove this decision")
            }
            .font(.system(size: 11.5))
            .lineLimit(1)
            if isEditing {
                HStack(spacing: 8) {
                    TextField("What was decided", text: $text, axis: .vertical).textFieldStyle(.roundedBorder).focused($writing).onSubmit(save)
                        .onExitCommand { edit(false) }
                    Button("Cancel") { edit(false) }.keyboardShortcut(.cancelAction)
                    Button("Save", action: save).buttonStyle(.borderedProminent)
                }
                .controlSize(.small)
                .onAppear {
                    text = decision.what
                    writing = true
                }
            } else if !isReplaced, names.isMentioned(in: decision.what) {
                MessageText(text: "**\(decision.what)**")
            } else {
                Text(decision.what).font(.system(size: 13.5, weight: isReplaced ? .regular : .semibold)).strikethrough(isReplaced)
                    .foregroundStyle(isReplaced ? .secondary : .primary).textSelection(.enabled)
            }
            Group {
                if let question = decision.question { Text("Asked: \(question)").lineLimit(2).help(question) }
                if let words = decision.words, words != decision.what { Text("You: “\(words)”") }
                if let why = decision.why { Text("Why: \(why)") }
            }
            .font(.system(size: 12.5)).foregroundStyle(.secondary).textSelection(.enabled)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }

    private func save() {
        correct(text)
        edit(false)
    }
}

/// Who decided: you, or the CEO in your place.
private struct WhoTag: View {
    let by: Decision.By

    var body: some View {
        let color = by == .you ? Color.blue : CEO.color
        Text(by == .you ? "You" : "CEO, for you").font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.17)))
            .fixedSize()
    }
}

/// What was decided in a thread that isn't open any more.
struct ClosedThreadView: View {
    let thread: String
    let title: String
    @ObservedObject var ledger: Ledger
    let isInChat: (String) -> Bool
    let show: (String) -> Void
    let close: () -> Void
    @State private var editing: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text("Closed in T3 Code").font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                Spacer()
                if let url = T3Agents.threadURL(threadID: thread) { Button("Open Chat") { NSWorkspace.shared.open(url) } }
                Button("Close", action: close).keyboardShortcut(editing == nil ? .cancelAction : nil)
            }
            DecisionList(thread: thread, ledger: ledger, isInChat: isInChat, show: show, editing: $editing, folds: false)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
