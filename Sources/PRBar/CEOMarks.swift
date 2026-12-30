import Foundation

/// What the CEO puts in its answers for PRBar, on lines of their own that you don't see: decisions to save,
/// threads you handed over, and its answers to agents.
struct CEOMarks: Equatable {
    /// "[decision <id>] …", with what belongs to it on the lines below.
    struct Decided: Equatable {
        let id: String
        let what: String
        var asked: String? = nil
        var why: String? = nil
        /// Your exact words, which make it your decision.
        var words: String? = nil
        var replaces: String? = nil
    }

    /// "[answer <thread>]", with a group of lines for each question.
    struct Answer: Equatable {
        struct Item: Equatable {
            var asked: String? = nil
            var say: String? = nil
            var decision: String? = nil
            var why: String? = nil
            var replaces: String? = nil
        }

        let thread: String
        var items: [Item] = []
    }

    /// What's left for you to read.
    private(set) var text = ""
    private(set) var decided: [Decided] = []
    private(set) var answers: [Answer] = []
    /// Threads you put it in charge of, and those you took back, by id.
    private(set) var charge: [String] = []
    private(set) var giveBack: [String] = []
    /// Threads whose before and after goes with the answer, and those whose agent has to make one.
    private(set) var showProof: [String] = []
    private(set) var askProof: [String] = []

    private static let pattern = try! NSRegularExpression(pattern: #"^\[(decision|answer|charge|give back|ask proof|show proof|asked|say|why|words|replaces)(?:\s+([^\]]+))?\]\s*(.*)$"#,
                                                          options: .caseInsensitive)

    private static func mark(in line: String) -> (name: String, id: String?, value: String)? {
        let line = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t*`-"))
        guard let match = pattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
        func group(_ i: Int) -> String? { Range(match.range(at: i), in: line).map { line[$0].trimmingCharacters(in: .whitespaces) } }
        return (group(1)?.lowercased() ?? "", group(2), group(3) ?? "")
    }

    init(_ answer: String) {
        enum Place { case text, decision, answer }
        var place = Place.text
        /// A `[say]` can go on for several lines.
        var saying = false
        var kept: [String] = []

        for line in answer.components(separatedBy: "\n") {
            guard let (name, id, value) = Self.mark(in: line) else {
                if saying, !Self.startsPart(line) {
                    let i = answers.count - 1, j = answers[i].items.count - 1
                    answers[i].items[j].say = (answers[i].items[j].say ?? "") + "\n" + line
                    continue
                }
                saying = false
                if !line.trimmingCharacters(in: .whitespaces).isEmpty { place = .text }
                if place == .text { kept.append(line) }
                continue
            }
            saying = false
            switch name {
            case "decision" where id != nil:
                place = .decision
                decided.append(Decided(id: id ?? "", what: value))
            case "answer":
                place = .answer
                answers.append(Answer(thread: id ?? ""))
            case "charge", "give back":
                place = .text
                if name == "charge" { charge.append(id ?? value) } else { giveBack.append(id ?? value) }
            case "ask proof", "show proof":
                place = .text
                if name == "ask proof" { askProof.append(id ?? value) } else { showProof.append(id ?? value) }
            default:
                guard !value.isEmpty else { continue }
                switch place {
                case .text: continue
                case .decision:
                    let i = decided.count - 1
                    switch name {
                    case "asked": decided[i].asked = value
                    case "why": decided[i].why = value
                    case "words": decided[i].words = value
                    case "replaces": decided[i].replaces = value
                    default: break
                    }
                case .answer:
                    let key: WritableKeyPath<Answer.Item, String?>? = switch name {
                    case "asked": \.asked
                    case "say": \.say
                    case "decision": \.decision
                    case "why": \.why
                    case "replaces": \.replaces
                    default: nil
                    }
                    guard let key else { continue }
                    let i = answers.count - 1
                    // A line that's already there begins the next question.
                    if answers[i].items.last.map({ $0[keyPath: key] != nil }) ?? true { answers[i].items.append(.init()) }
                    answers[i].items[answers[i].items.count - 1][keyPath: key] = value
                    saying = name == "say"
                }
            }
        }
        for i in answers.indices {
            for j in answers[i].items.indices {
                answers[i].items[j].say = answers[i].items[j].say?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        decided.removeAll(where: \.what.isEmpty)
        text = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The marks of a message to you, which end what the CEO says to an agent.
    private static func startsPart(_ line: String) -> Bool {
        let line = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t*`-")).lowercased()
        return ["[thread ", "[question]", "[option]"].contains(where: line.hasPrefix) || line == "nothing"
    }
}

/// What PRBar checks itself, however sure the CEO is.
enum CEORules {
    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    // MARK: Handing over

    /// A thread as you may write about it.
    struct Named {
        let thread: String
        let title: String
        var pr: Int? = nil
    }

    /// Whether `message` hands this thread over: it says "take charge", and names the thread or was sent with
    /// it open. When that isn't certain, you get a button instead.
    static func handsOver(_ thread: Named, in message: CEO.Message, among others: [Named]) -> Bool {
        saysTakeCharge(message.text) && isAbout(thread, message, among: others)
    }

    static func saysTakeCharge(_ text: String) -> Bool {
        sentences(text).contains { sentence in
            guard matches(#"\btak(e|ing)\s+(full\s+)?charge\b"#, sentence),
                  !matches(#"\b(don['’]?t|do not|not|never|stop|no longer|without|if|when|before|unless)\b.*\btak(e|ing)\s+(full\s+)?charge\b"#, sentence) else { return false }
            // "Can you take charge of it?" asks for it; "Did you take charge of it?" doesn't.
            return !sentence.hasSuffix("?") || matches(#"\b(can|could|will|would)\s+you\b"#, sentence)
        }
    }

    /// Whether you wrote about this thread and no other one.
    static func isAbout(_ thread: Named, _ message: CEO.Message, among others: [Named]) -> Bool {
        let others = others.filter { $0.thread != thread.thread }
        if names(thread, message.text) { return true }
        let words = words(in: message.text)
        func score(_ named: Named) -> Int { self.words(in: named.title).intersection(words).count }
        let mine = score(thread), best = others.map(score).max() ?? 0
        if mine > best { return !others.contains { names($0, message.text) } }
        return message.open?.threadID == thread.thread && best == 0 && !others.contains { names($0, message.text) }
    }

    /// By its whole title, its link or its pull request.
    private static func names(_ thread: Named, _ text: String) -> Bool {
        if thread.thread.count > 8 && text.contains(thread.thread) || text.localizedCaseInsensitiveContains(thread.title) { return true }
        return thread.pr.map { matches("(?<![\\w])#?\($0)\\b", text) && $0 > 9 } ?? false
    }

    private static let ordinary: Set<String> = [
        "about", "after", "also", "back", "been", "charge", "chat", "does", "done", "from", "have", "into", "just", "make", "more", "only", "over",
        "please", "some", "take", "taking", "that", "them", "then", "there", "these", "they", "this", "thread", "threads", "until", "what", "when",
        "where", "which", "will", "with", "work", "working", "your",
    ]

    private static func words(in text: String) -> Set<String> {
        Set(text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 4 && !ordinary.contains($0) })
    }

    static func sentences(_ text: String) -> [String] {
        var found: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: [.bySentences, .localized]) { sentence, _, _, _ in
            found += (sentence ?? "").components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        return found
    }

    // MARK: What stays with you

    /// Merging and production always come to you.
    static func isYours(_ text: String) -> Bool {
        matches(#"\b(merg(e|es|ed|ing)|ship(s|ped|ping)?|deploy\w*|production|prod|go(es|ing)?\s+live|app\s+store|testflight|push(es|ed|ing)?\s+(\w+\s+)?to\s+(main|staging))\b"#, text)
    }

    /// Whether an agent's last message asks for one of those.
    static func asksForYours(_ message: String) -> Bool {
        sentences(message).contains { sentence in
            isYours(sentence) && (sentence.contains("?") || matches(#"\b(go[- ]ahead|say so|say the word|your (ok|okay|call|decision)|approv\w+|want me|shall i|should i|ready to|wait\w* (for|on) you|when you)\b"#, sentence))
        }
    }

    // MARK: Your words

    /// Whether you wrote `words`, however the quotation marks and spaces came through.
    static func wrote(_ words: String, in text: String) -> Bool {
        let words = plain(words)
        return words.count >= 2 && " \(plain(text)) ".contains(" \(words) ")
    }

    private static func plain(_ text: String) -> String {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }
}
