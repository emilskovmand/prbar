import PRBarCore
import SwiftUI

/// The before and after of a thread's work, or that there is none, on its card and in the CEO chat.
struct ProofPanel: View {
    enum Place { case card, chat }

    let slots: [ProofStore.Slot]
    var place = Place.card
    let open: () -> Void
    @State private var picked: String?

    private var slot: ProofStore.Slot? { slots.first { $0.id == picked } ?? slots.first }

    var body: some View {
        if let slot {
            VStack(alignment: .leading, spacing: 0) {
                if slots.count > 1 { SlotPicker(slots: slots, shown: slot.id) { picked = $0 }.padding([.horizontal, .top], 12) }
                if let proof = slot.proof {
                    Text(proof.change).font(.system(size: place == .card ? 14.5 : 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12).padding(.top, 11).padding(.bottom, 9)
                    if !proof.main.isEmpty {
                        PairView(pair: proof.main, imageHeight: place == .card ? 260 : 170, outdated: proof.freshness == .changed ? slot : nil)
                    } else if proof.freshness == .changed {
                        OutOfDate(slot: slot).padding(.horizontal, 12).padding(.bottom, 9)
                    }
                    Divider()
                    Trust(slot: slot, proof: proof, isShort: place == .chat).padding(.horizontal, 12).padding(.vertical, 9)
                } else {
                    NoProof(slot: slot, isSmall: place == .chat)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            // Not a button around it all, since there are buttons in it.
            .onTapGesture(perform: open)
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: "View the work", open)
        }
    }
}

/// "#418 | #419", for a thread with several pull requests.
struct SlotPicker: View {
    let slots: [ProofStore.Slot]
    let shown: String
    let pick: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(slots) { slot in
                    Button { pick(slot.id) } label: {
                        Text(slot.label).font(.system(size: 12, weight: .medium)).padding(.horizontal, 8).padding(.vertical, 2)
                            .foregroundStyle(slot.id == shown ? Color.white : .primary)
                            .background(RoundedRectangle(cornerRadius: 6).fill(slot.id == shown ? Color.accentColor : Color.primary.opacity(0.1)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(slot.id == shown ? .isSelected : [])
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Before and after next to each other, with the question above them when an AI answered it.
struct PairView: View {
    let pair: Proof.Pair
    let imageHeight: CGFloat
    /// What a click on a picture does; nil leaves the click to what's around it.
    var show: ((T3Work.Shot) -> Void)? = nil
    /// Set when the after is older than the code.
    var outdated: ProofStore.Slot? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let asked = pair.asked {
                Text("\(Text("Asked:").foregroundStyle(.secondary)) “\(asked)”").font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.bottom, 9)
            }
            Divider()
            if let picture = pair.picture {
                if let outdated { OutOfDate(slot: outdated).padding(.horizontal, 12).padding(.top, 9) }
                shot(picture).padding(10)
            } else {
                Columns {
                    side("Before", pair.before, isAfter: false)
                    Rectangle().fill(Color(nsColor: .separatorColor))
                    side("After", pair.after, isAfter: true)
                }
            }
        }
    }

    private func side(_ label: String, _ side: Proof.Side, isAfter: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            let title = Text(label).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(isAfter ? Color.green : .secondary)
            if isAfter, let outdated {
                OutOfDate(slot: outdated, title: title)
            } else {
                // As tall as the one with a button next to it.
                title.frame(minHeight: outdated == nil ? nil : OutOfDate.height)
            }
            if let image = side.image { shot(image) }
            if let number = side.number {
                Text(number).font(.system(size: 32, weight: .semibold).monospacedDigit()).foregroundStyle(isAfter ? .primary : .secondary)
                    .lineLimit(1).minimumScaleFactor(0.45)
            }
            if let text = side.text { Text(markdown(text)).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true) }
            if let caption = side.caption { Text(caption).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: isAfter && outdated != nil ? .contain : .combine)
    }

    @ViewBuilder private func shot(_ shot: T3Work.Shot) -> some View {
        let image = ShotImage(shot: shot, pixels: imageHeight > 300 ? 2000 : 1000)
            .aspectRatio(ShotImages.shape(of: shot), contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: imageHeight)
        if let show {
            Button { show(shot) } label: { image.contentShape(Rectangle()) }.buttonStyle(.plain).help("See it larger")
        } else {
            image
        }
    }

    /// Two equal columns with a line between them, as tall as the taller one.
    private struct Columns: Layout {
        private func height(_ width: CGFloat, _ views: Subviews) -> CGFloat {
            max(views[0].sizeThatFits(.init(width: width, height: nil)).height, views[2].sizeThatFits(.init(width: width, height: nil)).height)
        }

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 400
            return CGSize(width: width, height: height((width - 1) / 2, subviews))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let width = (bounds.width - 1) / 2
            subviews[0].place(at: bounds.origin, proposal: .init(width: width, height: bounds.height))
            subviews[1].place(at: CGPoint(x: bounds.minX + width, y: bounds.minY), proposal: .init(width: 1, height: bounds.height))
            subviews[2].place(at: CGPoint(x: bounds.minX + width + 1, y: bounds.minY), proposal: .init(width: width, height: bounds.height))
        }
    }
}

/// How sure you can be: what the agent says, and apart from that what PRBar has checked itself.
private struct Trust: View {
    let slot: ProofStore.Slot
    let proof: Proof
    /// Only what makes it weaker, next to a question.
    let isShort: Bool
    @EnvironmentObject private var store: ProofStore

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            AgentSays(proof: proof, isShort: isShort)
            VStack(alignment: .leading, spacing: 3) {
                Text("PRBar checked").fontWeight(.semibold).foregroundStyle(.primary)
                ProofText.checks(slot, store)
                if proof.freshness == .changed { Text(ProofText.code(proof)) }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// What an agent says about its own proof, each thing once and on its own line.
private struct AgentSays: View {
    let proof: Proof
    var isShort = false
    var spacing: CGFloat = 3

    var body: some View {
        let nothing = isShort ? nil : proof.nothingToCompare, how = isShort ? nil : proof.how
        let result = proof.tally.flatMap(ProofText.result), weak = ProofText.weak(proof)
        if proof.isFound || nothing != nil || how != nil || result != nil || !weak.isEmpty {
            VStack(alignment: .leading, spacing: spacing) {
                Text(proof.isFound ? "From its message" : "Agent says").fontWeight(.semibold).foregroundStyle(.primary)
                if proof.isFound { Text("PRBar took this out of what the agent wrote") }
                if let nothing { Text("Nothing to compare. \(nothing)") }
                if let result { result }
                if let how { Text(ProofText.line(how)) }
                ForEach(weak, id: \.self) { Text($0).foregroundStyle(.orange) }
            }
        }
    }
}

enum ProofText {
    /// On a line of its own, it needs no full stop.
    static func line(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isOneSentence = text.hasSuffix(".") && !text.hasSuffix("..") && !text.dropLast().contains(". ")
        return text.prefix(1).uppercased() + (isOneSentence ? text.dropFirst().dropLast() : text.dropFirst())
    }

    /// "10 questions: 7 better, 2 the same, 1 worse"
    static func result(_ tally: Proof.Tally) -> Text? {
        guard tally.better != nil || tally.worse != nil else { return nil }
        let better = tally.better ?? 0, worse = tally.worse ?? 0, same = tally.same ?? max(0, tally.asked - better - worse)
        let start = Text(verbatim: "\(tally.asked) question\(tally.asked == 1 ? "" : "s"): \(better) better, \(same) the same, ")
        return Text("\(start)\(Text(verbatim: "\(worse) worse").foregroundStyle(worse > 0 ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)))")
    }

    /// Everything that makes a proof weaker than it looks, one thing a line.
    static func weak(_ proof: Proof) -> [String] {
        let cautions = (proof.caution ?? "").split(whereSeparator: { $0 == ";" || $0.isNewline }).map { line(String($0)) }
            .filter { caution in !caution.isEmpty && !(proof.tally.map { repeats(caution, $0) } ?? false) }
        return [proof.tooFew.map(line)].compactMap { $0 } + cautions + (proof.notTested.isEmpty ? [] : ["Not tested: \(proof.notTested.joined(separator: ", "))"])
    }

    /// Whether it only says how many got worse, which the result says already. Anything else in it, and it stays.
    private static func repeats(_ caution: String, _ tally: Proof.Tally) -> Bool {
        guard let worse = tally.worse, result(tally) != nil else { return false }
        let words = caution.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let plain: Set<String> = ["of", "the", "questions", "question", "answers", "answer", "got", "were", "was", "are", "is", "worse", "\(worse)", "\(tally.asked)"]
        return words.contains("worse") && words.contains("\(worse)") && words.allSatisfy(plain.contains)
    }

    static func checks(_ slot: ProofStore.Slot, _ store: ProofStore) -> Text {
        guard let pr = slot.pr else { return Text("No pull request yet") }
        if pr.state == "merged" { return Text("Merged") }
        if pr.state == "closed" { return Text("Closed without merging") }
        return switch store.checks(of: pr) {
        case .passed: Text("GitHub checks passed").foregroundStyle(.green)
        case .failed: Text("GitHub checks failed").foregroundStyle(.red)
        case .running: Text("GitHub checks are still running")
        case .unknown: Text("No result from GitHub's checks yet")
        }
    }

    static func code(_ proof: Proof) -> String {
        if proof.isFound { return "It isn't known which version of the code this was made on" }
        return switch proof.freshness {
        case .current: "The code hasn't changed since this was made"
        case .changed: "The code has changed since this was made"
        case .unknown: "PRBar couldn't compare it with the latest code"
        }
    }
}

/// That the after is older than the code, and a way to a newer one when the agent isn't at it already.
private struct OutOfDate: View {
    let slot: ProofStore.Slot
    var title: Text? = nil
    @EnvironmentObject private var store: ProofStore

    /// Of a small button.
    static let height: CGFloat = 19

    var body: some View {
        // What it says also changes with time alone.
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            let renewal = store.renewal(of: slot)
            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        mark(renewal)
                        Spacer(minLength: 4)
                        if renewal.canAsk { button }
                    }
                    // Next to a question there's less room.
                    VStack(alignment: .leading, spacing: 4) {
                        mark(renewal)
                        if renewal.canAsk { button }
                    }
                }
                .frame(minHeight: Self.height)
                if let note = note(renewal) {
                    HStack(spacing: 5) {
                        if renewal == .asking { ProgressView().controlSize(.mini) }
                        Text(note).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 11.5))
        }
    }

    private func mark(_ renewal: ProofStore.Renewal) -> some View {
        HStack(spacing: 6) {
            title
            Text("Out of date").fontWeight(.semibold).foregroundStyle(.orange)
        }
        .fixedSize()
    }

    private var button: some View {
        Button("Get Latest Version") { store.ask(slot) }
            .controlSize(.small)
            .fixedSize()
            .help("Asks the agent to make this comparison again with its latest code. It doesn't approve or merge anything.")
    }

    private func note(_ renewal: ProofStore.Renewal) -> String? {
        switch renewal {
        case .possible: nil
        case .busy: "Wait, the agent is still working."
        case .stuck: "No sign of the agent for over an hour."
        case .asking: "Asking the agent"
        case .asked(let date, let byCEO): "\(byCEO ? "The CEO" : "You") asked for it \(relativeTime(date)) ago. It will appear here."
        case .unanswered(let date): "The agent was asked \(relativeTime(date)) ago, but hasn't made one."
        case .failed(let problem): "It didn't reach the agent. \(problem)"
        }
    }
}

private struct NoProof: View {
    let slot: ProofStore.Slot
    let isSmall: Bool

    var body: some View {
        VStack(spacing: 4) {
            Text("No before/after yet").font(.system(size: 14, weight: .semibold))
            Text("The agent hasn't shown what \(slot.pr.map { "#\($0.number)" } ?? "its work") changes.").font(.system(size: 12.5)).foregroundStyle(.secondary)
            AskButton(slot: slot).padding(.top, 8)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .padding(.vertical, isSmall ? 14 : 26)
    }
}

/// Asks the agent for a first before and after, and says what became of that.
private struct AskButton: View {
    let slot: ProofStore.Slot
    @EnvironmentObject private var store: ProofStore

    var body: some View {
        let request = store.requests[slot.requestKey]
        VStack(spacing: 5) {
            if request?.state == .sending {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Asking the agent")
                }
            } else if let request, request.state == .sent {
                TimelineView(.periodic(from: .now, by: 30)) { _ in Text("\(request.byCEO ? "The CEO asked" : "Asked") \(relativeTime(request.at)) ago") }
                Button("Ask Again") { store.ask(slot) }.buttonStyle(.link)
            } else {
                if let problem = request?.problem { Text("It didn't reach the agent. \(problem)").foregroundStyle(.orange) }
                Button("Ask for It") { store.ask(slot) }.buttonStyle(.borderedProminent)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// In an agent's large view: the comparison, large, and everything that's known about it.
struct ProofDetails: View {
    let slots: [ProofStore.Slot]
    @EnvironmentObject private var store: ProofStore
    @State private var picked: String?

    var body: some View {
        if let slot = slots.first(where: { $0.id == picked }) ?? slots.first {
            VStack(alignment: .leading, spacing: 10) {
                if slots.count > 1 { SlotPicker(slots: slots, shown: slot.id) { picked = $0 } }
                Group {
                    if let proof = slot.proof { details(slot, proof) } else { ScrollView { NoProof(slot: slot, isSmall: false) } }
                }
                .id(slot.id)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// What the agent says and what PRBar checked are always in view: the pictures get smaller for it, and
    /// scroll by themselves when that's not enough.
    private func details(_ slot: ProofStore.Slot, _ proof: Proof) -> some View {
        ViewThatFits(in: .vertical) {
            ForEach([420, 330, 240] as [CGFloat], id: \.self) { height in
                VStack(alignment: .leading, spacing: 12) {
                    comparison(slot, proof, imageHeight: height)
                    trust(slot, proof)
                    more(proof)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        comparison(slot, proof, imageHeight: 330)
                        more(proof)
                    }
                    .padding(.trailing, 2)
                }
                .frame(minHeight: 150, idealHeight: 150, maxHeight: .infinity)
                trust(slot, proof)
            }
            // A very small window.
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    trust(slot, proof)
                    comparison(slot, proof, imageHeight: 240)
                    more(proof)
                }
                .padding(.trailing, 2)
            }
        }
    }

    @ViewBuilder private func comparison(_ slot: ProofStore.Slot, _ proof: Proof, imageHeight: CGFloat) -> some View {
        Text(proof.change).font(.system(size: 17, weight: .semibold)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        let outdated = proof.freshness == .changed ? slot : nil
        if !proof.main.isEmpty {
            box(PairView(pair: proof.main, imageHeight: imageHeight, show: { show($0, of: proof) }, outdated: outdated))
        } else if let outdated {
            OutOfDate(slot: outdated)
        }
    }

    private func trust(_ slot: ProofStore.Slot, _ proof: Proof) -> some View {
        HStack(alignment: .top, spacing: 22) {
            AgentSays(proof: proof, spacing: 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 5) {
                Text("PRBar checked").fontWeight(.semibold).foregroundStyle(.primary)
                ProofText.checks(slot, store)
                Text(ProofText.code(proof))
                if !proof.images.isEmpty { Text("The pictures are saved on this Mac") }
                if let address = slot.pr?.url { Button("Open \(slot.label) on GitHub") { Browser.open(address, activate: true) }.buttonStyle(.link) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 13))
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func more(_ proof: Proof) -> some View {
        if !proof.more.isEmpty {
            Text("More comparisons").font(.system(size: 13, weight: .semibold)).padding(.top, 4)
            ForEach(Array(proof.more.enumerated()), id: \.offset) { _, pair in box(PairView(pair: pair, imageHeight: 320, show: { show($0, of: proof) })) }
        }
    }

    private func show(_ shot: T3Work.Shot, of proof: Proof) {
        ImageViewer.shared.show(URL(fileURLWithPath: shot.path), among: proof.images.map { URL(fileURLWithPath: $0.path) })
    }

    private func box(_ pair: PairView) -> some View {
        pair.padding(.top, pair.pair.asked == nil ? 0 : 10)
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.1)))
    }
}

/// Next to a question in the CEO chat: the same as on the agent's card.
struct ChatProof: View {
    let thread: String
    /// The question is about merging, so a missing proof matters too.
    var asksForYes = true
    @EnvironmentObject private var store: ProofStore

    var body: some View {
        let slots = store.slots(of: thread).filter { asksForYes || $0.proof != nil }
        if !slots.isEmpty {
            ProofPanel(slots: slots, place: .chat) { Threads.shared.opening = thread }
                .background(Color(nsColor: .windowBackgroundColor).opacity(0.75))
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.13)))
                .padding(.vertical, 3)
        }
    }
}
