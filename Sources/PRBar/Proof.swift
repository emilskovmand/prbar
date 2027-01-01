import CryptoKit
import Foundation

/// What an agent shows to prove that its work is an improvement: how it was before, and how it is now.
struct Proof: Equatable, Identifiable {
    /// One side of a comparison: a picture, words or a number.
    struct Side: Equatable {
        var image: T3Work.Shot? = nil
        var text: String? = nil
        var number: String? = nil
        var caption: String? = nil

        var isEmpty: Bool { image == nil && text == nil && number == nil }
    }

    struct Pair: Equatable {
        /// What an AI was asked, for its two answers.
        var asked: String? = nil
        var before = Side()
        var after = Side()
        /// One picture that has both in it.
        var picture: T3Work.Shot? = nil

        var isEmpty: Bool { picture == nil && (before.isEmpty || after.isEmpty) }
        var images: [T3Work.Shot] { [picture, before.image, after.image].compactMap { $0 } }
    }

    /// How many questions an AI was asked in both versions, and how the answers changed.
    struct Tally: Codable, Equatable {
        var asked: Int
        var times: Int?
        var better: Int?
        var same: Int?
        var worse: Int?

        static let enough = (asked: 10, times: 2)
        var isEnough: Bool { asked >= Self.enough.asked && (times ?? 1) >= Self.enough.times }
    }

    enum Freshness: String, Codable { case current, changed, unknown }

    /// The thread's id and the folder's name.
    let id: String
    let thread: String
    /// "owner/repo#number", once there is one.
    var pr: String?
    var change: String
    var main = Pair()
    var more: [Pair] = []
    var how: String? = nil
    var caution: String? = nil
    var notTested: [String] = []
    var tally: Tally? = nil
    /// Why there's nothing to compare, for work that changes nothing you'd notice.
    var nothingToCompare: String? = nil
    /// PRBar took it out of a message, instead of getting it from the agent.
    var isFound = false
    var savedAt = Date()
    var freshness = Freshness.unknown

    /// One nice answer says little about an AI, so this says how few there were.
    var tooFew: String? {
        guard main.asked != nil, tally?.isEnough != true else { return nil }
        guard let tally else { return "Only one example." }
        let questions = "\(tally.asked) question\(tally.asked == 1 ? "" : "s")"
        return tally.asked < Tally.enough.asked ? "Only \(questions)." : "Each question was only asked once."
    }

    var images: [T3Work.Shot] { ([main] + more).flatMap(\.images) }

    /// For the CEO, which can't see the pictures.
    var summary: String {
        func side(_ side: Side) -> String { [side.number, side.text, side.caption].compactMap { $0 }.joined(separator: ", ").ifEmpty("a picture") }
        var parts = [change]
        if let nothingToCompare { parts.append("Nothing to compare: \(nothingToCompare)") }
        if !main.isEmpty { parts.append(main.picture != nil ? "One picture with before and after." : "Before: \(side(main.before)). After: \(side(main.after)).") }
        if let tooFew { parts.append(tooFew) }
        if let caution { parts.append("Caution: \(caution)") }
        if !notTested.isEmpty { parts.append("Not tested: \(notTested.joined(separator: ", ")).") }
        if freshness == .changed { parts.append("The code changed after this was made.") }
        return parts.joined(separator: " ")
    }
}

extension String {
    func ifEmpty(_ other: String) -> String { isEmpty ? other : self }
}

/// `proof.json`, as an agent writes it.
struct ProofFile: Codable, Equatable {
    struct Side: Codable, Equatable {
        var image: String?
        var text: String?
        var number: String?
        var caption: String?
    }

    struct Pair: Codable, Equatable {
        var asked: String?
        var before: Side?
        var after: Side?
        var picture: String?
    }

    var change: String?
    var pr: String?
    var folder: String?
    var base: String?
    var commit: String?
    var asked: String?
    var before: Side?
    var after: Side?
    var picture: String?
    var how: String?
    var caution: String?
    var notTested: [String]?
    var questions: Proof.Tally?
    var more: [Pair]?
    var nothingToCompare: String?
    /// Written by PRBar itself, from a message.
    var found: Bool?

    static let name = "proof.json"
    private static let changeLimit = 160, textLimit = 600, captionLimit = 120

    /// The proof in a folder, with what's wrong with it. Pictures from elsewhere are copied into the folder,
    /// since the ones in temporary folders disappear.
    static func read(_ folder: URL, thread: String) -> (file: ProofFile?, proof: Proof?, problems: [String]) {
        let source = folder.appendingPathComponent(name)
        let file: ProofFile
        do {
            file = try JSONDecoder().decode(ProofFile.self, from: Data(contentsOf: source))
        } catch {
            return (nil, nil, ["proof.json can't be read: \(describe(error))"])
        }
        var problems: [String] = []
        func text(_ value: String?, _ limit: Int, _ what: String) -> String? {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            if value.count > limit { problems.append("\(what) has \(value.count) characters; at most \(limit) fit.") }
            return value
        }
        func image(_ path: String?, _ what: String) -> T3Work.Shot? {
            guard let path, !path.isEmpty else { return nil }
            guard let copy = keep(path, in: folder) else {
                problems.append("\(what): there's no picture at \(path)")
                return nil
            }
            return copy
        }
        func side(_ side: Side?, _ what: String) -> Proof.Side {
            guard let side else { return Proof.Side() }
            return Proof.Side(image: image(side.image, "\(what).image"), text: text(side.text, textLimit, "\(what).text"),
                              number: text(side.number, 14, "\(what).number"), caption: text(side.caption, captionLimit, "\(what).caption"))
        }
        func pair(_ pair: Pair, _ what: String) -> Proof.Pair {
            Proof.Pair(asked: text(pair.asked, textLimit, "\(what)asked"), before: side(pair.before, "\(what)before"),
                       after: side(pair.after, "\(what)after"), picture: image(pair.picture, "\(what)picture"))
        }

        /// It's shown anyway, but a whole phone screen can't be read on a card.
        func advise(_ pair: Proof.Pair) {
            guard [pair.before.image, pair.after.image].compactMap({ $0 }).contains(where: { ShotImages.shape(of: $0) < 0.6 }) else { return }
            problems.append("The pictures are too tall to read on a card. Crop both the same way, to the part that changed, at most 1.6 times as tall as wide.")
        }

        let nothing = text(file.nothingToCompare, textLimit, "nothingToCompare")
        let main = pair(Pair(asked: file.asked, before: file.before, after: file.after, picture: file.picture), "")
        advise(main)
        let more = (file.more ?? []).enumerated().map { pair($1, "more[\($0)].") }
        let change = text(file.change, changeLimit, "change")
        if change == nil { problems.append("change is missing: one plain sentence about what gets better.") }
        if main.isEmpty, nothing == nil {
            problems.append("before and after both need an image, a text or a number. If there's nothing to compare, say why in nothingToCompare.")
        }
        let pr = file.pr.flatMap(ProofFile.key)
        if file.pr?.isEmpty == false, pr == nil { problems.append("pr isn't an address or \"owner/repo#123\".") }
        for (i, extra) in more.enumerated() where extra.isEmpty { problems.append("more[\(i)] needs both a before and an after.") }
        // Without these there's nothing to show; anything else is shown as far as it goes.
        guard let change, !main.isEmpty || nothing != nil else { return (file, nil, problems) }

        let savedAt = (try? FileManager.default.attributesOfItem(atPath: source.path))?[.modificationDate] as? Date
        return (file, Proof(id: "\(thread)/\(folder.lastPathComponent)", thread: thread, pr: pr, change: change, main: main,
                            more: more.filter { !$0.isEmpty }, how: text(file.how, textLimit, "how"), caution: text(file.caution, textLimit, "caution"),
                            notTested: (file.notTested ?? []).filter { !$0.isEmpty }, tally: file.questions, nothingToCompare: main.isEmpty ? nothing : nil,
                            isFound: file.found == true, savedAt: savedAt ?? Date()), problems)
    }

    /// "owner/repo#number" from that or from an address, in lowercase like T3 Code has it.
    static func key(_ text: String) -> String? {
        guard let match = text.firstMatch(of: #/^(?:https://github\.com/)?([\w.-]+/[\w.-]+)(?:/pull/|#)(\d+)/?$/#) else { return nil }
        return "\(match.1.lowercased())#\(match.2)"
    }

    /// A picture in the proof's folder: the file itself, or a copy of one from elsewhere.
    static func keep(_ path: String, in folder: URL) -> T3Work.Shot? {
        let files = FileManager.default
        let given = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, relativeTo: folder).standardizedFileURL
        func changed(_ file: URL) -> Date? { (try? files.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date }
        let isHere = given.path.hasPrefix(folder.standardizedFileURL.path + "/")
        // Two pictures can have the same name in different folders.
        let tag = SHA256.hash(data: Data(given.path.utf8)).prefix(3).map { String(format: "%02x", $0) }.joined()
        let file = isHere ? given : folder.appendingPathComponent("\(tag)-\(given.lastPathComponent)")
        if !isHere, let new = changed(given), changed(file) != new {
            try? files.removeItem(at: file)
            // Keeps the time it was changed, which tells whether there's a newer one.
            try? files.copyItem(at: given, to: file)
        }
        guard ["png", "jpg", "jpeg", "webp"].contains(file.pathExtension.lowercased()), let at = changed(file) else { return nil }
        return T3Work.Shot(path: file.path, at: at)
    }

    private static func describe(_ error: Error) -> String {
        switch error as? DecodingError {
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .keyNotFound(_, let context):
            "\(context.codingPath.map(\.stringValue).joined(separator: ".").ifEmpty("it")): \(context.debugDescription)"
        case .dataCorrupted: "it isn't valid JSON."
        default: error.localizedDescription
        }
    }
}

/// The code a proof was made on, to see later whether it changed. It holds what the work itself changes in each
/// file, so new work from others that's merged into the branch makes no difference.
struct CodeState: Codable, Equatable {
    /// By file: what its changed lines hash to.
    var files: [String: String]
    /// Not in git yet, so it may never have been part of the work.
    var untracked: Set<String> = []
    /// The commit these are the changes since.
    var start: String? = nil

    /// What isn't among the changes `now` any more, though the rest is as it was. That's how it looks when work
    /// went into the base branch, and also when it was taken back. Nil when something else changed.
    func missing(from now: CodeState) -> Set<String>? {
        now.files.allSatisfy { files[$0.key] == $0.value } ? Set(files.keys.filter { now.files[$0] == nil && !untracked.contains($0) }) : nil
    }

    /// Whether `now` changes something else than this did.
    func differs(from now: CodeState) -> Bool {
        now.files.contains { files[$0.key] != $0.value } || files.contains { now.files[$0.key] == nil && !untracked.contains($0.key) }
    }

    /// Tests don't change what the work does.
    private static func counts(_ path: String) -> Bool {
        path.range(of: #"(^|/)(__tests__|[Tt]ests?|e2e)/|[._](test|spec)\.\w+$|Tests?\.swift$"#, options: .regularExpression) == nil
    }

    private static func hash(_ lines: [Substring]) -> String {
        SHA256.hash(data: Data(lines.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The changed lines of each file in a `git diff`, without where they are.
    init(diff: String) {
        files = [:]
        // The index line tells one version of a picture from the next; for text its lines do.
        var path: String?, lines: [Substring] = [], inHunk = false, index: Substring = ""
        func close() {
            if let path, Self.counts(path) { files[path] = Self.hash(lines) }
            lines = []
            inHunk = false
        }
        for line in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("diff --git ") {
                close()
                path = line.range(of: " b/", options: .backwards).map { String(line[$0.upperBound...]) }
            } else if line.hasPrefix("@@") {
                inHunk = true
            } else if inHunk {
                if line.hasPrefix("+") || line.hasPrefix("-") { lines.append(line) }
            } else if line.hasPrefix("+++ b/") {
                path = String(line.dropFirst(6))
            } else if line.hasPrefix("deleted file") {
                lines.append(line)
            } else if line.hasPrefix("index ") {
                index = line.split(separator: ".").last ?? ""
            } else if line.hasPrefix("Binary files ") {
                lines.append(index)
            }
        }
        close()
    }

    mutating func add(untracked path: String, _ content: Data) {
        guard Self.counts(path) else { return }
        untracked.insert(path)
        // As a diff shows a new file, so committing it changes nothing.
        guard var text = String(data: content, encoding: .utf8) else { return files[path] = Self.hash([Substring(content.base64EncodedString())]) }
        if text.hasSuffix("\n") { text.removeLast() }
        files[path] = Self.hash(content.isEmpty ? [] : text.split(separator: "\n", omittingEmptySubsequences: false).map { "+" + $0 })
    }
}
