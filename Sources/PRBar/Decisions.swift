import Foundation

/// Something that was decided in a thread, by you, or by the CEO when you had put it in charge.
struct Decision: Codable, Equatable, Identifiable {
    enum By: String, Codable { case you, ceo }

    struct Replacement: Codable, Equatable {
        let by: String
        let at: Date
    }

    /// Short, since the CEO writes it: "d12".
    var id = ""
    let thread: String
    let title: String
    let by: By
    /// One sentence that makes sense without knowing the thread.
    var what: String
    var question: String? = nil
    var why: String? = nil
    /// Your own words, or the answer you picked.
    var words: String? = nil
    var at = Date()
    /// The message in the CEO's chat it was decided in.
    var entry: String? = nil
    /// The agent's request it answered, by T3 Code's id.
    var request: String? = nil
    var replaced: Replacement? = nil
    /// Filled in from older messages.
    var addedAfterwards: Bool? = nil
    /// An answer you gave with a click has no sentence yet; how often the CEO was asked for one.
    var wordingTries: Int? = nil
}

/// A thread you put the CEO in charge of.
struct Charge: Codable, Equatable {
    let thread: String
    let title: String
    var since = Date()
    /// The line in the chat that says so.
    var entry: String? = nil
    /// Its answers since you last wrote about the thread, and when the last one was.
    var answers = 0
    var answeredAt: Date? = nil

    /// After this many answers in a row without you, the CEO stops and tells you.
    static let limit = 3
    var isUsedUp: Bool { answers >= Self.limit }
}

/// The decisions and the threads the CEO is in charge of. They're kept apart from the chat, so they survive a
/// new one, and they never leave this Mac.
final class Ledger: ObservableObject {
    private struct Saved: Codable {
        var decisions: [Decision] = []
        var charges: [String: Charge] = [:]
        var lastID = 0
        var known: [String] = []
        var readUntil = Date()
    }

    @Published private var saved = Saved() { didSet { save() } }
    private let file: URL?
    private static let knownLimit = 1000

    init(file: URL?) {
        self.file = file
        guard let file, let data = try? Data(contentsOf: file) else { return }
        do {
            saved = try JSONDecoder().decode(Saved.self, from: data)
        } catch {
            // Never written over: what's in it can't be found anywhere else.
            NSLog("PRBar: couldn't read the decisions, so they're set aside: \(error)")
            let aside = file.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: file, to: aside)
        }
    }

    private func save() {
        guard let file, let data = try? JSONEncoder().encode(saved) else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch { NSLog("PRBar: couldn't save the decisions: \(error)") }
    }

    // MARK: Decisions

    /// A thread's decisions, newest first.
    func decisions(in thread: String) -> [Decision] {
        // Those of the same moment stay in the order they were asked in.
        saved.decisions.enumerated().filter { $0.element.thread == thread }
            .sorted { $0.element.at == $1.element.at ? $0.offset < $1.offset : $0.element.at > $1.element.at }.map(\.element)
    }

    func decision(_ id: String) -> Decision? { saved.decisions.first { $0.id == id } }

    /// Those that count now, newest first.
    var standing: [Decision] { saved.decisions.filter { $0.replaced == nil }.sorted { $0.at > $1.at } }

    /// Whether `by` may replace the decision `id`: the CEO never replaces one of yours.
    func canReplace(_ id: String, in thread: String, by: Decision.By) -> Bool {
        guard let old = decision(id), old.thread == thread, old.replaced == nil else { return false }
        return by == .you || old.by == .ceo
    }

    /// Saves a decision, and marks the one it replaces: `replacing`, or the one that answered the same question.
    @discardableResult func add(_ decision: Decision, replacing: String? = nil) -> Decision {
        var decision = decision
        var saved = saved
        saved.lastID += 1
        decision.id = "d\(saved.lastID)"
        saved.decisions.append(decision)
        self.saved = saved
        let same = decision.question.flatMap { question in
            standing.first { $0.id != decision.id && $0.thread == decision.thread && $0.at <= decision.at && $0.question == question }
        }
        for old in Set([replacing, same?.id].compactMap { $0 }) { replace(old, with: decision.id) }
        return self.decision(decision.id) ?? decision
    }

    func replace(_ old: String, with new: String) {
        guard old != new, let decision = decision(new), canReplace(old, in: decision.thread, by: decision.by),
              let i = saved.decisions.firstIndex(where: { $0.id == old }) else { return }
        saved.decisions[i].replaced = .init(by: new, at: decision.at)
    }

    func correct(_ id: String, to what: String) {
        let what = what.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !what.isEmpty else { return }
        change(id) {
            $0.what = what
            $0.wordingTries = nil
        }
    }

    /// Takes a decision out. One it had replaced counts again.
    func remove(_ id: String) {
        var saved = saved
        saved.decisions.removeAll { $0.id == id }
        for i in saved.decisions.indices where saved.decisions[i].replaced?.by == id { saved.decisions[i].replaced = nil }
        self.saved = saved
    }

    // MARK: Wording

    static let wordingLimit = 3

    /// Answers you gave with a click, still without a sentence that says what they mean.
    var unworded: [Decision] { saved.decisions.filter { ($0.wordingTries ?? Self.wordingLimit) < Self.wordingLimit } }

    func triedWording(_ ids: [String]) {
        var saved = saved
        for i in saved.decisions.indices where ids.contains(saved.decisions[i].id) { saved.decisions[i].wordingTries? += 1 }
        self.saved = saved
    }

    /// Puts in the sentence for an answer you gave, unless you wrote one yourself in the meantime.
    func word(_ id: String, _ what: String) {
        guard decision(id)?.wordingTries != nil else { return }
        correct(id, to: what)
    }

    private func change(_ id: String, _ change: (inout Decision) -> Void) {
        guard let i = saved.decisions.firstIndex(where: { $0.id == id }) else { return }
        change(&saved.decisions[i])
    }

    // MARK: In charge

    var charges: [Charge] { saved.charges.values.sorted { $0.since < $1.since } }

    func charge(of thread: String) -> Charge? { saved.charges[thread] }

    func take(_ thread: String, title: String, entry: String?) {
        saved.charges[thread] = Charge(thread: thread, title: title, entry: entry)
    }

    @discardableResult func giveBack(_ thread: String) -> Charge? { saved.charges.removeValue(forKey: thread) }

    func answered(_ thread: String) {
        saved.charges[thread]?.answers += 1
        saved.charges[thread]?.answeredAt = Date()
    }

    /// You wrote about the thread, so the CEO may go on.
    func heardFromYou(about thread: String) {
        guard let charge = saved.charges[thread], charge.answers > 0 else { return }
        saved.charges[thread]?.answers = 0
    }

    // MARK: Requests

    /// Requests whose answer is accounted for: saved as a decision, or given by the CEO.
    var known: Set<String> { Set(saved.known) }
    func isKnown(_ request: String) -> Bool { saved.known.contains(request) }

    func know(_ request: String) {
        guard !isKnown(request) else { return }
        saved.known = (saved.known + [request]).suffix(Self.knownLimit)
    }

    /// The answer didn't come from here after all.
    func forget(_ request: String) { if isKnown(request) { saved.known.removeAll { $0 == request } } }

    /// Up to when T3 Code was read for answers you gave there.
    var readUntil: Date { saved.readUntil }

    /// Kept once a minute, not at every look.
    func read(until date: Date) { if date.timeIntervalSince(saved.readUntil) > 60 { saved.readUntil = date } }
}
