import AppKit
import PRBarCore

/// What the pull requests in messages change, so a badge can say it next to the number.
final class PullRequestNames: ObservableObject {
    static let shared = PullRequestNames(lookUp: PullRequestNames.askGitHub)

    enum State: String { case open, draft, merged, closed }

    struct Named: Equatable {
        let repo: String
        let number: Int
        /// What it changes, without the labels in front of its title.
        let title: String
        let url: URL
        var state: State

        var key: String { PullRequestNames.key(repo, number) }
    }

    /// How they're doing, by key. Badges read it when they're drawn.
    @Published private(set) var states: [String: State] = [:]
    private(set) var known: [String: Named] = [:]
    /// Changes when a message could get other badges.
    private(set) var version = 0

    /// Your pull requests and the ones to review, which PRBar keeps up to date anyway.
    private var listed: Set<String> = []
    /// The repositories they're in, with the highest number seen in each.
    private var repos: [String: Int] = [:]
    /// Their names as GitHub spells them, which its lookup by address insists on.
    private var spelling: [String: String] = [:]
    /// When GitHub was asked about one, by key, also when it doesn't exist.
    private var asked: [String: Date] = [:]
    private var wanted: Set<String> = []
    private var asking = false
    private let lookUp: ((_ keys: [String]) throws -> [Named])?
    private let queue = DispatchQueue(label: "prbar.names", qos: .utility)

    init(lookUp: ((_ keys: [String]) throws -> [Named])? = nil) { self.lookUp = lookUp }

    static func key(_ repo: String, _ number: Int) -> String { "\(repo.lowercased())#\(number)" }

    func update(_ prs: [PullRequest]) {
        let named = prs.map {
            Named(repo: $0.repo, number: $0.number, title: Self.title($0.title), url: $0.url,
                  state: $0.mergedAt != nil ? .merged : $0.isDraft ? .draft : .open)
        }
        listed = Set(named.map(\.key))
        add(named)
    }

    private func add(_ named: [Named]) {
        var known = known
        for pr in named { known[pr.key] = pr }
        guard known != self.known else { return }
        let changed = known.mapValues(\.title) != self.known.mapValues(\.title)
        self.known = known
        spelling = Dictionary(known.values.map { ($0.repo.lowercased(), $0.repo) }, uniquingKeysWith: { a, _ in a })
        repos = Dictionary(known.values.map { ($0.repo.lowercased(), $0.number) }, uniquingKeysWith: max)
        if changed { version += 1 }
        states = known.mapValues(\.state)
    }

    // MARK: Finding them

    /// The pull request a text means with "#123" or "owner/repo#123". Without a repository it has to be the
    /// only one with that number; ones PRBar doesn't know yet are looked up, and get their badge after that.
    func find(repo: String?, number: Int) -> Named? {
        if let repo {
            if spelling[repo.lowercased()] == nil { spelling[repo.lowercased()] = repo }
            want([Self.key(repo, number)])
            return known[Self.key(repo, number)]
        }
        // "#3" is more often the third of something.
        guard number >= 10 else { return nil }
        // A repository's older half is left alone, since a low number there rarely is what's meant.
        want(repos.filter { number > $0.value / 2 && number <= $0.value + 500 }.map { Self.key($0.key, number) })
        let matches = repos.keys.compactMap { known[Self.key($0, number)] }
        return matches.count == 1 ? matches[0] : nil
    }

    private func want(_ keys: [String]) {
        guard lookUp != nil else { return }
        let now = Date()
        let new = keys.filter { key in
            guard !listed.contains(key), known[key]?.state != .merged else { return false }
            // One that was open may have been merged or closed since, and a failed lookup deserves another try.
            return now.timeIntervalSince(asked[key] ?? .distantPast) > 600
        }
        guard !new.isEmpty else { return }
        for key in new { asked[key] = now }
        wanted.formUnion(new)
        // Asked for while text is being drawn, so all of a message's are looked up together a moment later.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.askNext() }
    }

    private func askNext() {
        guard let lookUp, !asking, !wanted.isEmpty else { return }
        let keys = Array(wanted.sorted().prefix(50))
        wanted.subtract(keys)
        asking = true
        let spelled = keys.map { key -> String in
            let split = key.split(separator: "#").map(String.init)
            return split.count == 2 ? "\(spelling[split[0]] ?? split[0])#\(split[1])" : key
        }
        queue.async { [weak self] in
            let found = Result { try lookUp(spelled) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.asking = false
                switch found {
                case .success(let found): self.add(found.filter { !self.listed.contains($0.key) })
                case .failure(let error): NSLog("PRBar: couldn't look up pull requests: \(error)")
                }
                self.askNext()
            }
        }
    }

    private static func askGitHub(_ keys: [String]) throws -> [Named] {
        // By address, since asking a repository for one that isn't there is an error.
        let parts = keys.enumerated().compactMap { i, key -> String? in
            let split = key.split(separator: "#")
            guard split.count == 2, let number = Int(split[1]), split[0].range(of: #"^[\w.-]+/[\w.-]+$"#, options: .regularExpression) != nil else { return nil }
            return "a\(i): resource(url: \"https://github.com/\(split[0])/pull/\(number)\") { ...pr }"
        }
        guard !parts.isEmpty else { return [] }
        let query = "query { \(parts.joined(separator: " ")) } fragment pr on PullRequest { number title url state isDraft repository { nameWithOwner } }"
        return try named(in: try Shell.run(["gh", "api", "graphql", "-f", "query=\(query)"]))
    }

    static func named(in answer: Data) throws -> [Named] {
        struct Answer: Decodable {
            struct PR: Decodable {
                struct Repository: Decodable { let nameWithOwner: String }
                // An address can also lead to an issue, which has none of these.
                let number: Int?
                let title: String?
                let url: URL?
                let state: String?
                let isDraft: Bool?
                let repository: Repository?
            }
            let data: [String: PR?]
        }
        return try JSONDecoder().decode(Answer.self, from: answer).data.values.compactMap { pr in
            guard let pr, let number = pr.number, let title = pr.title, let url = pr.url, let repo = pr.repository?.nameWithOwner else { return nil }
            let state: State = switch pr.state {
            case "MERGED": .merged
            case "CLOSED": .closed
            default: pr.isDraft == true ? .draft : .open
            }
            return Named(repo: repo, number: number, title: Self.title(title), url: url, state: state)
        }
    }

    /// "[staging] ABC-123 | Fix the thing" and "fix(ui): the thing" as what they say.
    static func title(_ title: String) -> String {
        var text = title.trimmingCharacters(in: .whitespaces)
        let labels = [#"^\[[^\]]*\]\s*[|:-]?\s*"#, #"^[A-Z][A-Z0-9]+-\d+\s*[|:-]?\s*"#, #"^(feat|fix|chore|docs|refactor|test|perf|build|ci|style|revert)(\([^)]*\))?!?:\s*"#]
        while let range = labels.lazy.compactMap({ text.range(of: $0, options: .regularExpression) }).first, range.upperBound < text.endIndex {
            text.removeSubrange(range)
        }
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    // MARK: In a text

    /// A mention of a pull request: where it is, and what to look it up with.
    struct Mention: Equatable {
        let range: NSRange
        let repo: String?
        let number: Int
    }

    private static let number = try! NSRegularExpression(pattern: #"(?<![\w/#&.-])(?:([\w.-]+/[\w.-]+))?#(\d{1,6})(?![\w-]|\.\d)"#)
    private static let address = try! NSRegularExpression(pattern: #"^https://github\.com/([\w.-]+/[\w.-]+)/pull/(\d+)/?$"#)

    static func mentions(in text: String) -> [Mention] {
        number.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let digits = Range(match.range(at: 2), in: text), let number = Int(text[digits]) else { return nil }
            return Mention(range: match.range, repo: Range(match.range(at: 1), in: text).map { String(text[$0]) }, number: number)
        }
    }

    /// The pull request a link is to, unless it's to something in it, such as a comment.
    static func pullRequest(at url: URL) -> (repo: String, number: Int)? {
        let text = url.absoluteString
        guard let match = address.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let repo = Range(match.range(at: 1), in: text), let digits = Range(match.range(at: 2), in: text), let number = Int(text[digits]) else { return nil }
        return (String(text[repo]), number)
    }

    /// Whether a link's words only are the number or the address, which a badge can take the place of.
    static func isOnlyNumber(_ words: String) -> Bool {
        words.range(of: #"^((PR|pull request)\s*)?([\w.-]+/[\w.-]+)?#?\d+$|^https://\S+$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    func isMentioned(in text: String) -> Bool {
        text.contains("#") && Self.mentions(in: text).contains { find(repo: $0.repo, number: $0.number) != nil }
    }
}
