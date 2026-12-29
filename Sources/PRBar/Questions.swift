import Foundation
import PRBarCore

/// Questions an agent asks you together: from its question tool, or ones the CEO found in what it wrote.
struct QuestionSet: Codable, Equatable, Identifiable {
    struct Option: Codable, Equatable {
        /// As the agent wrote it, which is what goes back as the answer.
        let label: String
        var description: String? = nil

        private static let mark = "(Recommended)"
        var isRecommended: Bool { label.localizedCaseInsensitiveContains(Self.mark) }
        /// Without the "(Recommended)", which is shown as a tag.
        var title: String {
            label.replacingOccurrences(of: Self.mark, with: "", options: .caseInsensitive).trimmingCharacters(in: .whitespaces)
        }
    }

    struct Question: Codable, Equatable, Identifiable {
        let id: String
        let text: String
        var options: [Option] = []
        var allowsSeveral = false

        var recommended: Option? { options.first(where: \.isRecommended) }
    }

    /// The request's id in T3 Code, or one of PRBar's own for questions the agent only wrote.
    let id: String
    let threadID: String
    let title: String
    let questions: [Question]
    /// T3 Code holds the request open, and takes the answers for exactly these questions.
    let isRequest: Bool
}

/// What you answer to one question: options, or your own words.
struct QuestionAnswer: Codable, Equatable {
    var picked: [String] = []
    var text = ""

    var isEmpty: Bool { picked.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// As T3 Code takes it: your text, one label, or a list of them.
    func value(for question: QuestionSet.Question) -> Any {
        if !text.isEmpty { return text }
        return question.allowsSeveral ? picked : picked.first ?? ""
    }

    var shown: String {
        text.isEmpty ? picked.map { QuestionSet.Option(label: $0).title }.joined(separator: ", ") : text
    }
}

/// Your answers while you give them and on their way to the agent. The CEO's chat and the agent's own view
/// show the same ones.
final class Answers: ObservableObject {
    enum Status: Equatable {
        case open, sending
        case sent
        /// Somewhere else, such as in T3 Code itself.
        case answeredElsewhere
        case failed(String)
    }

    struct Draft: Equatable {
        var answers: [String: QuestionAnswer] = [:]
        /// The question you're at; past the last one you look over your answers.
        var step = 0
        var status = Status.open
        /// The CEO answers this one, in a thread you put it in charge of.
        var byCEO = false

        /// You have started on it.
        var isBegun: Bool { status != .open || step > 0 || answers.values.contains { !$0.isEmpty } }
    }

    @Published private(set) var drafts: [String: Draft] = [:]
    /// Takes the answers to the agent.
    var deliver: (QuestionSet, [String: QuestionAnswer]) -> Void = { _, _ in }

    func draft(_ set: QuestionSet) -> Draft { drafts[set.id] ?? Draft() }

    func isComplete(_ set: QuestionSet) -> Bool { left(set) == 0 }

    /// How many questions you haven't answered yet.
    func left(_ set: QuestionSet) -> Int {
        let draft = draft(set)
        switch draft.status {
        case .sent, .sending, .answeredElsewhere: return 0
        case .open, .failed: return set.questions.filter { draft.answers[$0.id]?.isEmpty ?? true }.count
        }
    }

    // MARK: Answering

    /// A click on an option. With one question to answer, that sends it.
    func pick(_ option: QuestionSet.Option, for question: QuestionSet.Question, in set: QuestionSet) {
        guard canEdit(set) else { return }
        var draft = draft(set)
        var answer = draft.answers[question.id] ?? QuestionAnswer()
        answer.text = ""
        if question.allowsSeveral {
            if let i = answer.picked.firstIndex(of: option.label) { answer.picked.remove(at: i) } else { answer.picked.append(option.label) }
            draft.answers[question.id] = answer
            drafts[set.id] = draft
        } else {
            answer.picked = [option.label]
            draft.answers[question.id] = answer
            drafts[set.id] = draft
            goOn(set)
        }
    }

    func write(_ text: String, for question: QuestionSet.Question, in set: QuestionSet) {
        guard canEdit(set) else { return }
        var draft = draft(set)
        draft.answers[question.id] = QuestionAnswer(picked: text.isEmpty ? draft.answers[question.id]?.picked ?? [] : [], text: text)
        drafts[set.id] = draft
    }

    /// Done with this question: on to the next, or off with the answer when it's the only one.
    func goOn(_ set: QuestionSet) {
        guard canEdit(set) else { return }
        var draft = draft(set)
        guard draft.step >= set.questions.count || draft.answers[set.questions[draft.step].id]?.isEmpty == false else { return }
        if set.questions.count == 1 { return send(set) }
        draft.step = min(draft.step + 1, set.questions.count)
        drafts[set.id] = draft
    }

    func go(to step: Int, in set: QuestionSet) {
        guard canEdit(set) else { return }
        var draft = draft(set)
        draft.step = min(max(step, 0), set.questions.count)
        drafts[set.id] = draft
    }

    /// Fills in the recommended option where you haven't answered. It isn't sent: you look it over first.
    func useRecommended(_ set: QuestionSet) {
        guard canEdit(set) else { return }
        var draft = draft(set)
        for question in set.questions where draft.answers[question.id]?.isEmpty ?? true {
            if let option = question.recommended { draft.answers[question.id] = QuestionAnswer(picked: [option.label]) }
        }
        draft.step = set.questions.firstIndex { draft.answers[$0.id]?.isEmpty ?? true } ?? set.questions.count
        drafts[set.id] = draft
    }

    func send(_ set: QuestionSet) {
        guard canEdit(set), isComplete(set) else { return }
        drafts[set.id]?.status = .sending
        deliver(set, draft(set).answers)
    }

    private func canEdit(_ set: QuestionSet) -> Bool {
        switch draft(set).status {
        case .open, .failed: return true
        case .sending, .sent, .answeredElsewhere: return false
        }
    }

    /// The CEO answers these itself, which you can't do at the same time. No when you have begun.
    func claim(_ set: QuestionSet, with given: [String: QuestionAnswer]) -> Bool {
        guard !draft(set).isBegun else { return false }
        drafts[set.id] = Draft(answers: given, status: .sending, byCEO: true)
        return true
    }

    /// It didn't after all, so they're open to you again.
    func release(_ id: String) { if drafts[id]?.byCEO == true, drafts[id]?.status == .sending { drafts[id] = nil } }

    // MARK: Outcome

    func delivered(_ id: String) { drafts[id]?.status = .sent }

    /// Your answers stay filled in, to send again.
    func failed(_ id: String, _ message: String) {
        guard drafts[id]?.status == .sending else { return }
        drafts[id]?.status = .failed(message)
    }

    /// T3 Code says how a request was answered: here, there or through the CEO's chat.
    func closed(_ id: String, with answers: [String: QuestionAnswer]) {
        guard drafts[id]?.status != .sent, drafts[id]?.status != .answeredElsewhere else { return }
        let before = drafts[id], mine = before?.status == .sending
        drafts[id] = Draft(answers: answers.isEmpty ? before?.answers ?? [:] : answers, step: 0, status: mine ? .sent : .answeredElsewhere, byCEO: mine && before?.byCEO == true)
    }
}
