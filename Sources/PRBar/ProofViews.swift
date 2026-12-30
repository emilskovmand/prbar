import PRBarCore
import SwiftUI

/// The before and after of a thread's work, or that there is none, on its card and in the CEO chat.
struct ProofPanel: View {
    enum Place { case card, chat }

    let slots: [ProofStore.Slot]
    var place = Place.card
    /// Room at the top for a button on top of the panel.
    var trailing: CGFloat = 0
    let open: () -> Void
    @State private var picked: String?

    private var slot: ProofStore.Slot? { slots.first { $0.id == picked } ?? slots.first }

    var body: some View {
        if let slot {
            VStack(alignment: .leading, spacing: 0) {
                if slots.count > 1 { SlotPicker(slots: slots, shown: slot.id) { picked = $0 }.padding([.horizontal, .top], 12).padding(.trailing, trailing) }
                if let proof = slot.proof {
                    Text(proof.change).font(.system(size: place == .card ? 14.5 : 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12).padding(.top, 11).padding(.bottom, 9)
                        .padding(.trailing, slots.count > 1 ? 0 : trailing)
                    if !proof.main.isEmpty {
                        PairView(pair: proof.main, imageHeight: place == .card ? 260 : 170)
                        Divider()
                    } else {
                        Divider()
                    }
                    Trust(slot: slot, proof: proof, isShort: place == .chat).padding(.horizontal, 12).padding(.vertical, 9)
                    if proof.freshness == .changed {
                        Divider()
                        Changed(slot: slot).padding(.horizontal, 12).padding(.vertical, 9)
                    }
                } else {
                    NoProof(slot: slot, isSmall: place == .chat).padding(.trailing, slots.count > 1 ? 0 : trailing).padding(.leading, slots.count > 1 ? 0 : trailing)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let asked = pair.asked {
                Text("\(Text("Asked:").foregroundStyle(.secondary)) “\(asked)”").font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.bottom, 9)
            }
            Divider()
            if let picture = pair.picture {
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
            Text(label).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(isAfter ? Color.green : .secondary)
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
        .accessibilityElement(children: .combine)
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
        VStack(alignment: .leading, spacing: 3) {
            if let says { Text("\(Text(proof.isFound ? "From its message:" : "Agent says:").fontWeight(.semibold).foregroundStyle(.primary)) \(says)") }
            Text("\(Text("PRBar checked:").fontWeight(.semibold).foregroundStyle(.primary)) \(ProofText.checks(slot, store))")
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var says: Text? {
        var parts: [Text] = []
        if !isShort, let nothing = proof.nothingToCompare { parts.append(Text("nothing to compare. \(nothing)")) }
        if !isShort, let how = proof.how { parts.append(Text(ProofText.sentence(how))) }
        if let tally = proof.tally, let result = ProofText.result(tally) { parts.append(Text(result)) }
        parts += ProofText.weak(proof).map { Text($0).foregroundStyle(Color.orange) }
        if parts.isEmpty { return proof.isFound ? Text("PRBar took this out of what the agent wrote.") : nil }
        return parts.dropFirst().reduce(parts[0]) { Text("\($0) \($1)") }
    }
}

enum ProofText {
    static func sentence(_ text: String) -> String { text.hasSuffix(".") || text.hasSuffix("!") || text.hasSuffix("?") ? text : text + "." }

    static func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// "7 answers got better, 2 stayed the same, 1 got worse."
    static func result(_ tally: Proof.Tally) -> String? {
        guard tally.better != nil || tally.worse != nil else { return nil }
        return "Of \(tally.asked) questions, \(tally.better ?? 0) got better, \(tally.same ?? max(0, tally.asked - (tally.better ?? 0) - (tally.worse ?? 0))) stayed the same and \(tally.worse ?? 0) got worse."
    }

    /// Everything that makes a proof weaker than it looks.
    static func weak(_ proof: Proof) -> [String] {
        [proof.tooFew, proof.caution.map(sentence), proof.notTested.isEmpty ? nil : "Not tested: \(proof.notTested.joined(separator: ", "))."].compactMap { $0 }
    }

    static func checks(_ slot: ProofStore.Slot, _ store: ProofStore, isSentence: Bool = false) -> Text {
        func text(_ text: String) -> Text { Text(isSentence ? capital(text) : text) }
        guard let pr = slot.pr else { return text("no pull request yet.") }
        if pr.state == "merged" { return text("merged.") }
        if pr.state == "closed" { return text("closed without merging.") }
        return switch store.checks(of: pr) {
        case .passed: Text("GitHub checks passed.").foregroundStyle(.green)
        case .failed: Text("GitHub checks failed.").foregroundStyle(.red)
        case .running: Text("GitHub checks are still running.")
        case .unknown: text("no result from GitHub's checks yet.")
        }
    }

    static func code(_ proof: Proof) -> String {
        if proof.isFound { return "It isn't known which version of the code this was made on." }
        return switch proof.freshness {
        case .current: "The work's code hasn't changed since this was handed over."
        case .changed: "The work's code changed after this was handed over."
        case .unknown: "PRBar couldn't compare it with the latest code."
        }
    }
}

/// The work changed after the proof was made.
private struct Changed: View {
    let slot: ProofStore.Slot

    var body: some View {
        HStack(spacing: 10) {
            Text("Made before the latest changes. The result may differ now.").font(.system(size: 12)).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            AskButton(slot: slot, title: "Ask for a New One")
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
            AskButton(slot: slot, title: "Ask for It", isMain: true).padding(.top, 8)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .padding(.vertical, isSmall ? 14 : 26)
    }
}

/// Asks the agent for a before and after, and says what became of that.
private struct AskButton: View {
    let slot: ProofStore.Slot
    let title: String
    var isMain = false
    @EnvironmentObject private var store: ProofStore

    var body: some View {
        let request = store.requests[slot.requestKey]
        // Asking for a new one starts over when there's a newer proof.
        let counts = request.map { $0.at > (slot.proof?.savedAt ?? .distantPast) } ?? false
        VStack(spacing: 5) {
            if counts, request?.state == .sending {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Asking the agent")
                }
            } else if counts, let request, request.state == .sent {
                TimelineView(.periodic(from: .now, by: 30)) { _ in Text("\(request.byCEO ? "The CEO asked" : "Asked") \(relativeTime(request.at)) ago") }
                Button("Ask Again") { store.ask(slot) }.buttonStyle(.link)
            } else {
                if counts, let problem = request?.problem { Text("It didn't reach the agent. \(problem)").foregroundStyle(.orange) }
                if isMain {
                    Button(title) { store.ask(slot) }.buttonStyle(.borderedProminent)
                } else {
                    Button(title) { store.ask(slot) }
                }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: !isMain, vertical: true)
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
        if proof.freshness == .changed { Changed(slot: slot) }
        if !proof.main.isEmpty { box(PairView(pair: proof.main, imageHeight: imageHeight, show: { show($0, of: proof) })) }
    }

    private func trust(_ slot: ProofStore.Slot, _ proof: Proof) -> some View {
        HStack(alignment: .top, spacing: 22) {
            VStack(alignment: .leading, spacing: 5) {
                Text(proof.isFound ? "From its message" : "The agent says").fontWeight(.semibold)
                if proof.isFound { Text("PRBar took this out of what the agent wrote.").foregroundStyle(.secondary) }
                if let nothing = proof.nothingToCompare { Text("Nothing to compare. \(nothing)") }
                if let tally = proof.tally, let result = ProofText.result(tally) { Text(result) }
                if let how = proof.how { Text(ProofText.capital(ProofText.sentence(how))).foregroundStyle(.secondary) }
                ForEach(ProofText.weak(proof), id: \.self) { Text($0).foregroundStyle(.orange) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 5) {
                Text("PRBar checked").fontWeight(.semibold)
                Text("\(ProofText.checks(slot, store, isSentence: true))").foregroundStyle(.secondary)
                Text(ProofText.code(proof)).foregroundStyle(proof.freshness == .changed ? .orange : .secondary)
                if !proof.images.isEmpty { Text("The pictures are saved on this Mac.").foregroundStyle(.secondary) }
                if let address = slot.pr?.url { Button("Open \(slot.label) on GitHub") { Browser.open(address, activate: true) }.buttonStyle(.link) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 13))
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
