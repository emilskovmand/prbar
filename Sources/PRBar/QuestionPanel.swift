import SwiftUI

/// An agent's questions, one at a time, with its options and room for your own words. One question is
/// answered with a click; several are sent together, after you have looked them over.
struct QuestionPanel: View {
    let set: QuestionSet
    @ObservedObject var answers: Answers
    @ObservedObject private var names = PullRequestNames.shared
    /// Off where something around it already says that it's answered.
    var showsOutcome = true

    private var draft: Answers.Draft { answers.draft(set) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch draft.status {
            case .sent, .answeredElsewhere:
                if showsOutcome {
                    Label(draft.byCEO ? "The CEO answered" : draft.status == .sent ? "Answered" : "Answered elsewhere", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.green)
                }
                summary(editable: false)
            case .sending:
                summary(editable: false)
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(draft.byCEO ? "The CEO is answering" : "The CEO is passing it on").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            case .open, .failed:
                if case .failed(let message) = draft.status {
                    Label(message, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if draft.step < set.questions.count {
                    question(set.questions[draft.step])
                } else {
                    summary(editable: true)
                }
                controls
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: One question

    @ViewBuilder private func question(_ question: QuestionSet.Question) -> some View {
        let answer = draft.answers[question.id] ?? QuestionAnswer()
        HStack(alignment: .firstTextBaseline) {
            if Threads.hasLinks(question.text) || names.isMentioned(in: question.text) {
                MessageText(text: "**\(question.text)**")
            } else {
                Text(markdown(question.text)).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            if set.questions.count > 1 { steps }
        }
        if question.allowsSeveral { Text("You can pick several").font(.system(size: 11.5)).foregroundStyle(.secondary) }
        ForEach(question.options, id: \.label) { option in
            OptionRow(option: option, several: question.allowsSeveral, picked: answer.picked.contains(option.label)) {
                answers.pick(option, for: question, in: set)
            }
        }
        ownWords(question, answer)
    }

    private func ownWords(_ question: QuestionSet.Question, _ answer: QuestionAnswer) -> some View {
        HStack(alignment: .bottom, spacing: 6) {
            MessageField(text: Binding(get: { answer.text }, set: { answers.write($0, for: question, in: set) }), focus: nil,
                         label: "Your own answer") { answers.goOn(set) }
                .overlay(alignment: .topLeading) {
                    if answer.text.isEmpty {
                        Text(question.options.isEmpty ? "Write your answer" : "Write your own answer").font(.system(size: 13)).foregroundStyle(.secondary)
                            .padding(.horizontal, 10).padding(.vertical, 7).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.14)))
            // A single choice goes on by itself; your own words and several picks need to be finished.
            if !answer.isEmpty, question.allowsSeveral || !answer.text.isEmpty {
                Button(set.questions.count == 1 ? "Send" : "Next") { answers.goOn(set) }.buttonStyle(.borderedProminent)
            }
        }
        // Another question gets a fresh field.
        .id(question.id)
    }

    private var steps: some View {
        HStack(spacing: 3) {
            ForEach(Array(set.questions.enumerated()), id: \.offset) { i, question in
                Capsule()
                    .fill(i == draft.step ? CEO.color : draft.answers[question.id]?.isEmpty == false ? .green : Color.primary.opacity(0.15))
                    .frame(width: 14, height: 4)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Question \(draft.step + 1) of \(set.questions.count)")
    }

    // MARK: All of them

    private func summary(editable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(set.questions.enumerated()), id: \.offset) { i, question in
                let answer = draft.answers[question.id] ?? QuestionAnswer()
                VStack(alignment: .leading, spacing: 1) {
                    Text(markdown(Threads.withoutLinks(question.text))).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(editable ? nil : 2)
                    HStack(alignment: .firstTextBaseline) {
                        Text(answer.isEmpty ? "Not answered" : answer.shown).font(.system(size: 13, weight: .medium))
                            .foregroundStyle(answer.isEmpty ? .orange : .primary)
                        Spacer(minLength: 6)
                        if editable { Button("Change") { answers.go(to: i, in: set) }.buttonStyle(.link).font(.system(size: 12)) }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var controls: some View {
        let several = set.questions.count > 1
        let looksOver = draft.step >= set.questions.count
        let open = set.questions.filter { draft.answers[$0.id]?.isEmpty ?? true }
        if several || looksOver {
            HStack(spacing: 8) {
                if draft.step > 0 { Button("Back") { answers.go(to: draft.step - 1, in: set) } }
                if !looksOver { Text("\(draft.step + 1) of \(set.questions.count)").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary) }
                Spacer(minLength: 0)
                if looksOver {
                    Button("Send \(set.questions.count) answers") { answers.send(set) }.buttonStyle(.borderedProminent).disabled(!open.isEmpty)
                } else if open.contains(where: { $0.recommended != nil }) {
                    Button(open.count == set.questions.count ? "Use all recommended" : "Use recommended for the rest") { answers.useRecommended(set) }
                        .help("Fills them in. You look them over before they're sent.")
                }
            }
            .controlSize(.small)
        } else if case .failed = draft.status {
            Button("Try Again") { answers.send(set) }.controlSize(.small)
        }
    }
}

private struct OptionRow: View {
    let option: QuestionSet.Option
    let several: Bool
    let picked: Bool
    let pick: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: pick) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: several ? (picked ? "checkmark.square.fill" : "square") : (picked ? "largecircle.fill.circle" : "circle"))
                    .font(.system(size: 12)).foregroundStyle(picked ? CEO.color : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(markdown(Threads.withoutLinks(option.title))).font(.system(size: 13, weight: .medium))
                    if let description = option.description, !description.isEmpty {
                        Text(markdown(Threads.withoutLinks(description))).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if option.isRecommended { Text("Recommended").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.green).fixedSize() }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(hovered ? 0.09 : 0.04)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(picked ? CEO.color : Color.primary.opacity(0.12)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}
