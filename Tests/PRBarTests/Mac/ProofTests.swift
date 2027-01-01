import AppKit
import SQLite3
import XCTest
@testable import PRBar
@testable import PRBarCore

/// The before and after of agents' work, from made-up proofs, messages and repositories.
final class ProofTests: XCTestCase {
    private var dir: TemporaryDirectory!
    private var folder: URL { dir.url.appendingPathComponent("proof") }

    override func setUpWithError() throws {
        dir = try TemporaryDirectory()
        try execute("""
            CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, title TEXT, payload_json TEXT, deleted_at TEXT, archived_at TEXT);
            CREATE TABLE orchestration_v2_projection_turn_items (thread_id TEXT, node_id TEXT, ordinal INTEGER, type TEXT, updated_at TEXT, payload_json TEXT, run_id TEXT);
            """)
    }

    private func execute(_ sql: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open(dir.url.appendingPathComponent("statev2.sqlite").path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }

    /// A thread with pull requests, as T3 Code has them.
    private func thread(_ id: String, _ prs: [(number: Int, state: String, mergedAt: String?)] = [], parent: String? = nil) throws {
        let links = prs.map { pr in
            #"{"repository":"acme/shop","number":\#(pr.number),"url":"https://github.com/acme/shop/pull/\#(pr.number)","source":"created","snapshot":{"state":"\#(pr.state)","isDraft":false,"checksState":"passing","baseBranch":"main","mergedAt":\#(pr.mergedAt.map { "\"\($0)\"" } ?? "null")}}"#
        }
        let lineage = parent.map { #","lineage":{"relationshipToParent":"subagent","parentThreadId":"\#($0)"}"# } ?? ""
        try execute("DELETE FROM orchestration_v2_projection_threads WHERE thread_id = '\(id)'; INSERT INTO orchestration_v2_projection_threads VALUES ('\(id)', 'T', '{\"pullRequests\":[\(links.joined(separator: ","))]\(lineage)}', NULL, NULL)")
    }

    private func say(_ thread: String, _ text: String) throws {
        let json = String(decoding: try JSONEncoder().encode(["text": text]), as: UTF8.self).replacingOccurrences(of: "'", with: "''")
        try execute("INSERT INTO orchestration_v2_projection_turn_items (thread_id, ordinal, type, payload_json) VALUES ('\(thread)', 1, 'assistant_message', '\(json)')")
    }

    private func picture(_ file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: file)
    }

    @discardableResult private func proof(_ thread: String, _ json: String) throws -> URL {
        let place = folder.appendingPathComponent(thread).appendingPathComponent("one")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: place.appendingPathComponent("proof.json"))
        return place
    }

    private func read(_ store: ProofStore, idle: [String: Date] = [:], open: Set<String> = [], github: [String: PullRequest] = [:], now: Date = Date())
        -> (proofs: [Proof], pullRequests: [String: [T3Work.ThreadPR]]?) {
        store.read(folder, idle: idle, open: open, github: github, now: now)
    }

    private func store() -> ProofStore { ProofStore(folder: nil, work: T3Work(stateDirectory: dir.url)) }

    private func check(_ place: URL) throws -> String { try String(contentsOf: place.appendingPathComponent("check.txt"), encoding: .utf8) }

    private static let number = #"{"change":"Fewer wrong sizes.","before":{"number":"12"},"after":{"number":"0"}"#

    // MARK: The form

    func testReadsAProofAndCopiesPicturesFromElsewhere() throws {
        try thread("a")
        let temporary = dir.url.appendingPathComponent("tmp/before.png")
        try picture(temporary)
        let place = try proof("a", #"{"change":"The list shows.","before":{"image":"\#(temporary.path)"},"after":{"image":"after.png","caption":"All rows"},"notTested":["Android"]}"#)
        try picture(place.appendingPathComponent("after.png"))

        let store = store()
        let first = try XCTUnwrap(read(store).proofs.first)
        XCTAssertEqual(first.notTested, ["Android"])
        XCTAssertEqual(first.main.after.caption, "All rows")
        XCTAssertTrue(try check(place).hasPrefix("OK"))

        try FileManager.default.removeItem(at: temporary)
        let image = try XCTUnwrap(read(store).proofs.first?.main.before.image)
        XCTAssertEqual(URL(fileURLWithPath: image.path).deletingLastPathComponent().lastPathComponent, "one", "the copy is shown when the original is gone")
    }

    func testTellsTheAgentWhatIsWrong() throws {
        try thread("a")
        let place = try proof("a", #"{"before":{"number":"1"},"pr":"nonsense"}"#)
        let store = store()
        XCTAssertEqual(read(store).proofs, [])
        let answer = try check(place)
        for problem in ["change is missing", "before and after both need", "pr isn't an address"] { XCTAssertTrue(answer.contains(problem), answer) }

        try proof("a", "{")
        _ = read(store)
        XCTAssertTrue(try check(place).contains("isn't valid JSON"))

        try proof("a", #"{"change":"Safer.","nothingToCompare":"A security update."}"#)
        XCTAssertEqual(read(store).proofs.first?.nothingToCompare, "A security update.")
        XCTAssertTrue(try check(place).hasPrefix("OK"))
    }

    func testSaysWhenAnAIWasAskedTooLittle() throws {
        try thread("a")
        func tooFew(_ questions: String) throws -> String? {
            try proof("a", #"{"change":"Better answers.","asked":"How much?","before":{"text":"?"},"after":{"text":"12"}\#(questions)}"#)
            return read(store()).proofs.first?.tooFew
        }
        XCTAssertEqual(try tooFew(""), "Only one example.")
        XCTAssertEqual(try tooFew(#","questions":{"asked":4,"times":2}"#), "Only 4 questions.")
        XCTAssertEqual(try tooFew(#","questions":{"asked":12}"#), "Each question was only asked once.")
        XCTAssertNil(try tooFew(#","questions":{"asked":10,"times":2,"better":7,"worse":1}"#))
        XCTAssertNotNil(ProofText.result(.init(asked: 10, times: 2, better: 7, same: nil, worse: 1)))
        XCTAssertNil(ProofText.result(.init(asked: 10, times: 2)))
    }

    func testTheExampleInTheGuideIsRight() throws {
        let guide = ProofGuide.text(folder: "/f")
        let json = try XCTUnwrap(guide.components(separatedBy: "```json").last?.components(separatedBy: "```").first)
        let file = try JSONDecoder().decode(ProofFile.self, from: Data(json.utf8))
        XCTAssertEqual(file.questions, .init(asked: 10, times: 2, better: 7, same: 2, worse: 1))
        XCTAssertTrue(guide.contains("PRBar removes them 3 days after the pull request is merged or closed"))
    }

    // MARK: Threads and pull requests

    func testOneForEachPullRequestAndWhatIsMissing() throws {
        try thread("a", [(1, "open", nil), (2, "open", nil), (3, "merged", "2026-12-30T10:00:00Z")])
        try proof("a", Self.number + #","pr":"https://github.com/Acme/shop/pull/2"}"#)
        let now = try XCTUnwrap(parseISO("2026-12-30T12:00:00Z"))
        let found = read(store(), open: ["a"], now: now)
        let shown = ProofStore(folder: nil, proofs: found.proofs, pullRequests: found.pullRequests ?? [:])
        XCTAssertEqual(shown.slots(of: "a").map(\.label), ["#2", "#1"])
        XCTAssertEqual(shown.slots(of: "a").map { $0.proof == nil }, [false, true])
        XCTAssertEqual(shown.checks(of: try XCTUnwrap(shown.slots(of: "a").first?.pr)), .passed)
        XCTAssertEqual(shown.slots(of: "b"), [])
    }

    func testWorkFromBeforeThePullRequestFollowsItAndIsRemovedThreeDaysAfterTheMerge() throws {
        try thread("a")
        let place = try proof("a", Self.number + "}")
        let store = store(), now = try XCTUnwrap(parseISO("2026-12-30T12:00:00Z"))
        XCTAssertNil(read(store, now: now).proofs.first?.pr)
        try thread("a", [(7, "open", nil)])
        XCTAssertEqual(read(store, now: now).proofs.first?.pr, "acme/shop#7")
        try thread("a", [(7, "merged", "2026-12-30T12:00:00Z")])
        XCTAssertEqual(read(store, now: now.addingTimeInterval(3 * 86400 - 60)).proofs.count, 1)
        XCTAssertEqual(read(store, now: now.addingTimeInterval(3 * 86400 + 60)).proofs.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: place.path))
    }

    func testWorkThatIsNeverMergedIsRemovedThreeDaysAfterItIsClosed() throws {
        let store = store(), closed = "2026-12-30T12:00:00Z", now = try XCTUnwrap(parseISO(closed))
        let early = now.addingTimeInterval(3 * 86400 - 60), late = now.addingTimeInterval(3 * 86400 + 60)
        func links(_ state: String) -> String {
            #"{"pullRequests":[{"repository":"acme/shop","number":7,"source":"created","snapshot":{"state":"\#(state)","closedAt":\#(state == "closed" ? "\"\(closed)\"" : "null")}}]}"#
        }
        try thread("a")
        try proof("a", Self.number + #","pr":"acme/shop#7"}"#)
        // With its pull request still open, a settled thread's proof stays.
        try execute("UPDATE orchestration_v2_projection_threads SET payload_json = json_set('\(links("open"))', '$.settledAt', '\(closed)')")
        XCTAssertEqual(read(store, now: late).proofs.count, 1)
        try execute("UPDATE orchestration_v2_projection_threads SET payload_json = '\(links("closed"))'")
        XCTAssertEqual(read(store, now: early).proofs.count, 1)
        XCTAssertEqual(read(store, now: late).proofs.count, 0)

        try thread("b")
        try proof("b", Self.number + "}")
        XCTAssertEqual(read(store, now: late).proofs.count, 1, "an open thread keeps it")
        try execute("UPDATE orchestration_v2_projection_threads SET payload_json = '{\"settledAt\":\"\(closed)\"}' WHERE thread_id = 'b'")
        XCTAssertEqual(read(store, now: early).proofs.count, 1)
        XCTAssertEqual(read(store, now: late).proofs.count, 0)
    }

    func testASubagentsProofBelongsToItsThread() throws {
        try thread("a")
        try thread("child", [(4, "open", nil)], parent: "a")
        try proof("child", Self.number + "}")
        let found = read(store(), open: ["a"])
        XCTAssertEqual(found.proofs.map(\.thread), ["a"])
        XCTAssertEqual(found.pullRequests?["a"]?.map(\.number), [4])
    }

    // MARK: In messages

    func testFindsPicturesAndTablesInMessages() {
        let pair = ProofFinder.proofs(in: "## The list\n**Before:** it's empty.\n![Before, May](/tmp/b.png)\n\n**After:** all rows.\n![After, May](/tmp/a.png)")
        XCTAssertEqual(pair.count, 1)
        XCTAssertEqual(pair.first?.before?.image, "/tmp/b.png")
        XCTAssertEqual(pair.first?.after?.image, "/tmp/a.png")

        XCTAssertEqual(ProofFinder.proofs(in: "![Before: 1 of 5. After: 4 of 5](/tmp/both.png)").first?.picture, "/tmp/both.png")

        let table = ProofFinder.proofs(in: """
            | Pull request | Before | After |
            |---|---|---|
            | [Years, #1](https://github.com/acme/shop/pull/1) | The arrow is off | 2026 opens |
            | [Sizes, #2](https://github.com/acme/shop/pull/2) | 41 | 0 |
            """)
        XCTAssertEqual(table.map(\.pr), ["acme/shop#1", "acme/shop#2"])
        XCTAssertEqual(table.map(\.change), ["Years, #1", "Sizes, #2"])
        XCTAssertEqual(table.last?.before?.number, "41")

        for text in ["I did it before lunch, and after that I tested.", "| Name | Size |\n|---|---|\n| a | 2 |", "```\n| Before | After |\n| 1 | 2 |\n```", "![Settings](/tmp/x.png)"] {
            XCTAssertEqual(ProofFinder.proofs(in: text), [], text)
        }
    }

    func testKeepsWhatItFindsUntilTheAgentHandsOverItsOwn() throws {
        try thread("a", [(1, "open", nil)])
        let image = dir.url.appendingPathComponent("tmp/both.png")
        try picture(image)
        // Only a path in one of the usual places counts, which a test's folder is as well.
        try say("a", "![Before and after](\(image.path))")
        let store = store()
        var found = read(store, idle: ["a": Date()], open: ["a"])
        XCTAssertEqual(found.proofs.map(\.isFound), [true])
        XCTAssertEqual(found.proofs.first?.pr, "acme/shop#1")
        try FileManager.default.removeItem(at: image)
        XCTAssertEqual(read(store, open: ["a"]).proofs.count, 1)

        try proof("a", Self.number + #","pr":"acme/shop#1"}"#)
        found = read(store, open: ["a"])
        let shown = ProofStore(folder: nil, proofs: found.proofs, pullRequests: found.pullRequests ?? [:])
        XCTAssertEqual(shown.slots(of: "a").map { $0.proof?.isFound }, [false])
    }

    // MARK: Changed code

    private func git(_ args: String..., in place: URL) throws {
        _ = try Shell.run(["git", "-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"] + args, cwd: place.path)
    }

    private func write(_ text: String, _ name: String, in place: URL) throws { try Data(text.utf8).write(to: place.appendingPathComponent(name)) }

    func testOnlyTheWorksOwnChangesMakeAProofOld() throws {
        let repo = dir.url.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try git("init", "-q", "-b", "main", in: repo)
        try write((1...30).map { "line \($0)\n" }.joined(), "list.swift", in: repo)
        try git("add", ".", in: repo)
        try git("commit", "-qm", "Start", in: repo)
        try git("checkout", "-qb", "work", in: repo)
        try write((1...30).map { $0 == 20 ? "better\n" : "line \($0)\n" }.joined(), "list.swift", in: repo)
        try write("new\nfile\n", "new.swift", in: repo)

        let before = try XCTUnwrap(ProofCode.state(of: repo.path, base: "main"))
        XCTAssertEqual(Set(before.files.keys), ["list.swift", "new.swift"])
        try git("add", ".", in: repo)
        try git("commit", "-qm", "Work", in: repo)
        XCTAssertFalse(before.differs(from: try XCTUnwrap(ProofCode.state(of: repo.path, base: "main"))), "committing it changes nothing")

        // Others change the same file higher up, and that's merged into the branch.
        try git("checkout", "-q", "main", in: repo)
        try write((0...30).map { "line \($0)\n" }.joined(), "list.swift", in: repo)
        try write("theirs\n", "other.swift", in: repo)
        try git("add", ".", in: repo)
        try git("commit", "-qm", "Theirs", in: repo)
        try git("checkout", "-q", "work", in: repo)
        try git("merge", "-q", "--no-edit", "main", in: repo)
        XCTAssertFalse(before.differs(from: try XCTUnwrap(ProofCode.state(of: repo.path, base: "main"))), "nor does the newest main")

        try FileManager.default.createDirectory(at: repo.appendingPathComponent("tests"), withIntermediateDirectories: true)
        try write("test\n", "tests/list.swift", in: repo)
        XCTAssertFalse(before.differs(from: try XCTUnwrap(ProofCode.state(of: repo.path, base: "main"))), "nor a test")

        try write("new\nother\n", "new.swift", in: repo)
        try git("add", ".", in: repo)
        try git("commit", "-qm", "Again", in: repo)
        let repository = try XCTUnwrap(ProofCode.repository(of: repo.path))
        XCTAssertTrue(before.differs(from: try XCTUnwrap(ProofCode.state(of: "work", base: "main", repository: repository))))
    }

    func testSaysThatTheCodeChanged() throws {
        let repo = dir.url.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try git("init", "-q", "-b", "main", in: repo)
        try git("commit", "-q", "--allow-empty", "-m", "Start", in: repo)
        try write("one\n", "a.swift", in: repo)
        try thread("a")
        try proof("a", Self.number + #","folder":"\#(repo.path)","base":"main"}"#)
        XCTAssertEqual(read(store()).proofs.first?.freshness, .current)
        try write("two\n", "a.swift", in: repo)
        XCTAssertEqual(read(store()).proofs.first?.freshness, .changed)
        try proof("a", Self.number + #","folder":"\#(repo.path)","base":"main","how":"again"}"#)
        XCTAssertEqual(read(store()).proofs.first?.freshness, .current, "a new one counts from the code as it is now")
    }

    func testWorkThatWentStraightIntoMainIsNotOutOfDate() throws {
        let repo = dir.url.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try git("init", "-q", "-b", "main", in: repo)
        try write("one\ntwo\n", "a.swift", in: repo)
        try write("one\n", "b.swift", in: repo)
        try git("add", ".", in: repo)
        try git("commit", "-qm", "Start", in: repo)
        try git("checkout", "-qb", "work", in: repo)
        try write("one\nbetter\n", "a.swift", in: repo)
        try write("better\n", "b.swift", in: repo)
        try thread("a")
        try proof("a", Self.number + #","folder":"\#(repo.path)","base":"main"}"#)
        func freshness() -> Proof.Freshness? { read(store()).proofs.first?.freshness }
        XCTAssertEqual(freshness(), .current)

        try git("commit", "-qam", "Work", in: repo)
        try git("branch", "-f", "main", "work", in: repo)
        XCTAssertEqual(freshness(), .current, "it's the same work, in main")

        try write("one\nagain\n", "a.swift", in: repo)
        XCTAssertEqual(freshness(), .changed, "then the agent goes on")
        try git("commit", "-qam", "More", in: repo)
        try git("branch", "-f", "main", "work", in: repo)
        XCTAssertEqual(freshness(), .changed, "also when that goes into main too")

        try git("revert", "--no-edit", "HEAD", "HEAD~1", in: repo)
        try git("branch", "-f", "main", "work", in: repo)
        XCTAssertEqual(freshness(), .changed, "or when all of it is taken back")
    }

    func testAnswersANewHandoverRightAway() throws {
        let repo = dir.url.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try git("init", "-q", "-b", "main", in: repo)
        try git("commit", "-q", "--allow-empty", "-m", "Start", in: repo)
        try thread("a")
        let running = store()
        let place = try proof("a", Self.number + #","folder":"\#(repo.path)","base":"main"}"#)
        XCTAssertEqual(read(running).proofs.first?.freshness, .current)

        try FileManager.default.removeItem(at: place.appendingPathComponent("check.txt"))
        try proof("a", Self.number + #","folder":"\#(repo.path)","base":"main","how":"again"}"#)
        XCTAssertEqual(read(running).proofs.first?.freshness, .current, "without waiting for the next look at the code")
        XCTAssertTrue(try check(place).hasPrefix("OK"), "also when the agent removed the last answer")
    }

    func testSaysEveryWarningOnce() {
        var proof = Proof(id: "a/one", thread: "a", pr: nil, change: "Better answers.", main: .init(asked: "How long?"), caution: "fish isn't proven better; 28 of 120 questions got worse; 28 got worse on fish.\nnewer recipes came later",
                          notTested: ["Android", "today's version"], tally: .init(asked: 120, times: 2, better: 80, same: 12, worse: 28))
        XCTAssertEqual(ProofText.weak(proof), ["Fish isn't proven better", "28 got worse on fish", "Newer recipes came later", "Not tested: Android, today's version"])
        proof.tally = .init(asked: 120, times: 2)
        XCTAssertTrue(ProofText.weak(proof).contains("28 of 120 questions got worse"), "it stays when nothing else says it")
        XCTAssertEqual(ProofText.line("one thing. And another."), "One thing. And another.")
    }

    // MARK: Asking

    func testWhenYouCanGetANewerVersion() {
        let now = Date(), made = now - 7200
        func renewal(_ isBusy: Bool, _ last: TimeInterval, asked: TimeInterval? = nil, _ state: ProofStore.Request.State = .sent) -> ProofStore.Renewal {
            ProofStore.renewal(.init(isBusy: isBusy, last: now - last), asked.map { .init(at: now - $0, state: state, byCEO: false) }, madeAt: made, now: now)
        }
        XCTAssertEqual(renewal(false, 600), .possible)
        XCTAssertEqual(renewal(true, 600), .busy)
        XCTAssertEqual(renewal(true, 3700), .stuck)
        XCTAssertEqual(renewal(false, 600, asked: 5, .sending), .asking)
        XCTAssertEqual(renewal(false, 600, asked: 5), .asked(now - 5, byCEO: false), "it hasn't started yet")
        XCTAssertEqual(renewal(true, 60, asked: 300), .asked(now - 300, byCEO: false))
        XCTAssertEqual(renewal(false, 60, asked: 300), .unanswered(now - 300), "it stopped without a new one")
        XCTAssertEqual(renewal(true, 3700, asked: 3800), .unanswered(now - 3800), "it hangs")
        XCTAssertEqual(renewal(false, 9000, asked: 3700), .unanswered(now - 3700), "it never started")
        XCTAssertEqual(renewal(false, 600, asked: 5, .failed), .failed(""))
        XCTAssertEqual(renewal(false, 600, asked: 7300), .possible, "the proof is newer than the request")
        XCTAssertEqual(ProofStore.renewal(nil, nil, madeAt: made, now: now), .possible)
    }

    func testAnAgentThatOnlyWaitsForAPullRequestIsNotBusy() {
        func isBusy(_ state: AgentState, _ waits: [AgentWait]) -> Bool {
            var agent = linked("a", state).agent
            agent.waits = waits
            return ProofStore.Activity(agent).isBusy
        }
        XCTAssertTrue(isBusy(.working, []))
        XCTAssertTrue(isBusy(.watching, [AgentWait(.job)]))
        XCTAssertFalse(isBusy(.idle, []))
        XCTAssertFalse(isBusy(.watching, [AgentWait(.pullRequest(.init(repo: "acme/shop", number: 1, title: nil, url: URL(string: "https://github.com/acme/shop/pull/1")!, isOwn: true, isReady: false)))]))
    }

    private func linked(_ id: String, _ state: AgentState = .idle) -> Store.LinkedAgent {
        Store.LinkedAgent(agent: Agent(id: "t3:\(id)", kind: .t3, source: "T3 Code", name: "Fix the list", state: state, detail: nil, lastActivity: nil, prRepo: nil,
                                       prNumber: nil, branches: [], ticket: nil, openURL: nil, resumeCommand: nil), pr: nil)
    }

    private func missing() -> ProofStore {
        ProofStore(folder: nil, pullRequests: ["a": [.init(key: "acme/shop#1", url: nil, state: "open", isDraft: false, checks: "passing", base: "main", mergedAt: nil)]])
    }

    func testTheCEOAsksOnceForEachPullRequest() throws {
        let proofs = missing(), ceo = CEO(file: nil, proofs: proofs)
        var sent: [String] = [], result: String?
        proofs.send = { _, message, done in
            sent.append(message)
            done(result)
        }
        let watched = CEONews.Watched(agent: "t3:a", title: "Fix the list", since: Date())
        result = "T3 Code is closed"
        XCTAssertEqual(ceo.askForProofs(["a"], about: [watched]), [])
        XCTAssertTrue(try XCTUnwrap(proofs.slots(of: "a").first.map(proofs.canCEOAsk)), "one that didn't arrive doesn't count")
        result = nil
        XCTAssertEqual(ceo.askForProofs(["a"], about: [watched]), [])
        XCTAssertEqual(sent.count, 2)
        XCTAssertTrue(sent[1].contains("#1") && sent[1].contains("README.md") && sent[1].contains("doesn't approve anything"))
        // The second time you hear about it instead.
        XCTAssertEqual(ceo.askForProofs(["a"], about: [watched]).count, 1)
        XCTAssertEqual(sent.count, 2)
        // You can always ask, and that doesn't give the CEO another turn.
        proofs.ask(try XCTUnwrap(proofs.slots(of: "a").first))
        XCTAssertEqual(sent.count, 3)
        XCTAssertFalse(try XCTUnwrap(proofs.slots(of: "a").first.map(proofs.canCEOAsk)))
    }

    func testTheCEOKnowsWhatThereIs() {
        let question = CEO.question(about: ["t3:a": .finished], ["t3:a": linked("a")], [:], chat: [], proofs: missing())
        XCTAssertTrue(question.contains("No before and after of #1 yet, and the agent wasn't asked for it."), question)
        XCTAssertTrue(question.contains("[ask proof <the thread's id>]"))

        let proof = Proof(id: "a/one", thread: "a", pr: "acme/shop#1", change: "Fewer wrong sizes.",
                          main: .init(before: .init(number: "41"), after: .init(number: "0")), notTested: ["Android"], freshness: .changed)
        XCTAssertEqual(proof.summary, "Fewer wrong sizes. Before: 41. After: 0. Not tested: Android. The code changed after this was made.")
    }

    func testMarksInTheCEOsAnswer() {
        let marks = CEOMarks("Ready to merge.\n[show proof a]\n[ask proof b]")
        XCTAssertEqual(marks.text, "Ready to merge.")
        XCTAssertEqual(marks.showProof, ["a"])
        XCTAssertEqual(marks.askProof, ["b"])
        XCTAssertNil(CEO.messageToYou(CEOMarks("[ask proof b]").text))
    }
}
