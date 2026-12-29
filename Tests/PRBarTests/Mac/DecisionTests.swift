import XCTest
@testable import PRBar
@testable import PRBarCore

/// Handing threads over to the CEO, the answers it gives there, and what's saved of it.
final class DecisionTests: XCTestCase {
    private let icons = CEORules.Named(thread: "a", title: "Show Hidden Labels in Exports", pr: 414)
    private let sync = CEORules.Named(thread: "b", title: "Fix the sync job", pr: 415)

    private func makeCEO(_ dir: TemporaryDirectory? = nil) -> CEO {
        let ceo = CEO(file: dir?.url.appendingPathComponent("chat.json"))
        ceo.agentsChanged([
            .init(agent: makeAgent("t3:a", name: icons.title, kind: .t3, state: .needsYou), pr: makePR(414)),
            .init(agent: makeAgent("t3:b", name: sync.title, kind: .t3, state: .needsYou), pr: makePR(415)),
        ])
        return ceo
    }

    private func wrote(_ ceo: CEO, _ text: String, open: OpenChat? = nil) {
        // Not connected, so nothing is sent; what you wrote still counts.
        ceo.chat.entries.append(.init(content: .you(text), open: open))
        ceo.current = [.init(text: text, open: open)]
    }

    private func watched(_ thread: String, requests: [String] = []) -> CEONews.Watched {
        .init(agent: "t3:\(thread)", title: thread == "a" ? icons.title : sync.title, since: Date(), requests: requests)
    }

    // MARK: Reading the CEO's lines

    func testReadsDecisionsAndLeavesThemOutOfTheText() {
        let marks = CEOMarks("""
            I told it to go on.

            [charge a]
            [decision a] The bank's name stays hidden in recordings
            [asked] May the name be visible?
            [words] Keep it hidden
            - **[replaces] d3**
            [decision b] The job retries twice
            """)
        XCTAssertEqual(marks.text, "I told it to go on.")
        XCTAssertEqual(marks.charge, ["a"])
        XCTAssertEqual(marks.decided, [
            .init(id: "a", what: "The bank's name stays hidden in recordings", asked: "May the name be visible?", words: "Keep it hidden", replaces: "d3"),
            .init(id: "b", what: "The job retries twice"),
        ])
    }

    func testReadsAnswersToAgentsNextToAMessageToYou() {
        let marks = CEOMarks("""
            [answer a]
            [asked] Icons visible?
            [say] Yes, show them
            [decision] Icons are visible
            [why] They say nothing about the customer
            [asked] And the rest?
            [say] Hide the names.
            Keep the amounts hidden too.
            [thread b]
            Approve the push.
            [question] Push it?
            """)
        XCTAssertEqual(marks.answers.count, 1)
        XCTAssertEqual(marks.answers.first?.items.map(\.say), ["Yes, show them", "Hide the names.\nKeep the amounts hidden too."])
        XCTAssertEqual(marks.answers.first?.items.map(\.decision), ["Icons are visible", nil])
        XCTAssertEqual(marks.text, "[thread b]\nApprove the push.\n[question] Push it?")
        XCTAssertNil(CEO.messageToYou(CEOMarks("[answer a]\n[say] Yes\nNOTHING").text))
        XCTAssertEqual(CEOMarks("Just an [answer] in a line").text, "Just an [answer] in a line")
    }

    // MARK: Handing over

    func testYourWordsHandOverOnlyWhenTheyAreClear() {
        func hands(_ text: String, open: String? = nil) -> Bool {
            CEORules.handsOver(icons, in: .init(text: text, open: open.map { OpenChat(place: .prbar, agent: "t3:\($0)", title: "") }), among: [icons, sync])
        }
        XCTAssertTrue(hands("Take charge of Show hidden labels in exports"))
        XCTAssertTrue(hands("Please take charge of the hidden labels one"))
        XCTAssertTrue(hands("take charge of #414"))
        XCTAssertTrue(hands("Take charge of this one", open: "a"))
        XCTAssertTrue(hands("Can you take charge of the hidden labels thread?"))
        XCTAssertFalse(hands("Take charge of this one", open: "b"))
        XCTAssertFalse(hands("Take charge of the sync job", open: "a"), "a thread you name wins over the open one")
        XCTAssertFalse(hands("Take charge of this one"), "which one?")
        XCTAssertFalse(hands("Don't take charge of the hidden labels yet"))
        XCTAssertFalse(hands("Did you take charge of the hidden labels?"))
        XCTAssertFalse(hands("Look at the hidden labels"))
    }

    func testTakingChargeAndGivingItBack() throws {
        let dir = try TemporaryDirectory()
        let ceo = makeCEO(dir)
        wrote(ceo, "Take charge of the hidden labels")
        ceo.take(CEOMarks("[charge a]\n[charge b]"))
        XCTAssertEqual(ceo.ledger.charges.map(\.thread), ["a"])
        XCTAssertEqual(ceo.chat.entries.compactMap(\.handover).map(\.isOffer), [false, true], "you didn't name the other one, so it's asked")

        let reopened = Ledger(file: dir.url.appendingPathComponent("decisions.json"))
        XCTAssertNotNil(reopened.charge(of: "a"), "kept when PRBar restarts")
        ceo.handOver(try XCTUnwrap(ceo.chat.entries.last?.id))
        XCTAssertEqual(Set(ceo.ledger.charges.map(\.thread)), ["a", "b"])
        ceo.takeBack("a")
        XCTAssertEqual(ceo.ledger.charges.map(\.thread), ["b"])
        XCTAssertTrue(ceo.chat.told?.last?.contains("took") == true)
    }

    // MARK: Decisions in the chat

    func testOnlyYourOwnWordsMakeADecisionYours() {
        let ceo = makeCEO()
        wrote(ceo, "Keep the name “hidden”, and go on.")
        ceo.take(CEOMarks("[decision a] The name stays hidden\n[words] keep the name hidden"))
        ceo.take(CEOMarks("[decision a] The amounts are visible\n[words] show the amounts"))
        ceo.take(CEOMarks("[decision a] The icons are visible"))
        XCTAssertEqual(ceo.ledger.decisions(in: "a").map(\.what), ["The name stays hidden"])
        XCTAssertEqual(ceo.ledger.decisions(in: "a").first?.by, .you)
        XCTAssertEqual(ceo.ledger.decisions(in: "a").first?.entry, ceo.chat.entries.first?.id)
        XCTAssertEqual(ceo.chat.told?.count, 2, "it hears why the others weren't saved")
    }

    func testWhatYouQuotedIsNotYours() {
        let ceo = makeCEO()
        ceo.chat.entries.append(.init(content: .you("What do you think?"), quotes: ["Show the amounts"]))
        ceo.current = [.init(text: "What do you think?", quotes: ["Show the amounts"])]
        ceo.take(CEOMarks("[decision a] The amounts are visible\n[words] Show the amounts"))
        XCTAssertTrue(ceo.ledger.decisions(in: "a").isEmpty)
    }

    func testALaterDecisionReplacesAnEarlierOne() {
        let ledger = Ledger(file: nil)
        let first = ledger.add(Decision(thread: "a", title: "A", by: .you, what: "Hide it", question: "Show the name?"))
        let second = ledger.add(Decision(thread: "a", title: "A", by: .you, what: "Show it", question: "Show the name?"))
        XCTAssertEqual(ledger.decision(first.id)?.replaced?.by, second.id)
        XCTAssertEqual(ledger.standing.map(\.id), [second.id])
        ledger.add(Decision(thread: "a", title: "A", by: .ceo, what: "Hide it after all"), replacing: second.id)
        XCTAssertNil(ledger.decision(second.id)?.replaced, "the CEO never replaces yours")
        ledger.remove(second.id)
        XCTAssertNil(ledger.decision(first.id)?.replaced, "without the one that replaced it, it counts again")
        ledger.correct(first.id, to: "Hide the name")
        XCTAssertEqual(ledger.decision(first.id)?.what, "Hide the name")
    }

    func testDecisionsThatCannotBeReadAreSetAside() throws {
        let dir = try TemporaryDirectory()
        let file = dir.url.appendingPathComponent("decisions.json")
        try Data("{broken".utf8).write(to: file)
        Ledger(file: file).add(Decision(thread: "a", title: "A", by: .you, what: "New"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.url.path).count, 2)
        XCTAssertEqual(Ledger(file: file).standing.map(\.what), ["New"])
    }

    // MARK: Answering agents

    private func answer(_ ceo: CEO, _ thread: String, say: String, asked: String = "Icons visible?", _ summary: T3Work.Summary, requests: [String] = []) -> CEONews? {
        ceo.answerAgents(CEOMarks("[answer \(thread)]\n[asked] \(asked)\n[say] \(say)\n[decision] Decided\n[why] Because").answers,
                         about: [watched("a", requests: requests), watched("b", requests: requests)], [thread: summary], besides: nil)
    }

    private func request(_ text: String, _ options: [String]) -> T3Work.Summary {
        .init(questions: [.init(id: "r", threadID: "a", title: icons.title, questions: [.init(id: "q", text: text, options: options.map { .init(label: $0) })], isRequest: true)], requests: ["r"])
    }

    func testAnswersOnlyThreadsItIsInChargeOf() {
        let ceo = makeCEO()
        ceo.connection = .needed  // nothing leaves the test
        ceo.ledger.take("a", title: icons.title, entry: nil)
        let summary = request("Icons visible?", ["Yes, show them (Recommended)", "No"])
        let other = answer(ceo, "b", say: "Yes, show them", summary)
        XCTAssertEqual(other?.parts.first?.about.map(\.agent), ["t3:b"], "yours to answer")
        XCTAssertEqual(ceo.answers.draft(summary.questions[0]).status, .open)
    }

    func testMergingAndProductionStayWithYou() {
        let ceo = makeCEO()
        ceo.connection = .needed
        ceo.ledger.take("a", title: icons.title, entry: nil)
        let merge = answer(ceo, "a", say: "Yes", request("Should I merge #414 to staging?", ["Yes", "No"]), requests: ["r"])
        XCTAssertTrue(merge?.parts.first?.text.contains("yours to decide") == true)
        XCTAssertEqual(merge?.parts.first?.questions?.id, "r", "you answer it right there")
        let hidden = answer(ceo, "a", say: "Yes, go ahead", asked: "Should it go on?", .init(latest: "All checks pass. Say so when I may merge it."))
        XCTAssertTrue(hidden?.parts.first?.text.contains("yours to decide") == true, "also when the CEO doesn't mention it")
        XCTAssertFalse(CEORules.asksForYours("I merged main into the branch. Should the button be blue?"))
    }

    func testStopsAfterThreeAnswersInARow() {
        let ceo = makeCEO()
        ceo.connection = .needed
        ceo.ledger.take("a", title: icons.title, entry: nil)
        for _ in 0..<3 { ceo.ledger.answered("a") }
        XCTAssertTrue(answer(ceo, "a", say: "Yes", request("Icons visible?", ["Yes"]), requests: ["r"])?.parts.first?.text.contains("3 times in a row") == true)
        ceo.hearFromYou([.init(text: "How is the sync job doing?")])
        XCTAssertEqual(ceo.ledger.charge(of: "a")?.answers, 3, "about another thread")
        ceo.hearFromYou([.init(text: "the hidden labels one can go on")])
        XCTAssertEqual(ceo.ledger.charge(of: "a")?.answers, 0)
    }

    func testDoesNotAnswerWhatYouStartedOnOrAPermission() {
        let ceo = makeCEO()
        ceo.connection = .needed
        ceo.ledger.take("a", title: icons.title, entry: nil)
        var summary = request("Icons visible?", ["Yes"])
        ceo.answers.write("Well", for: summary.questions[0].questions[0], in: summary.questions[0])
        XCTAssertTrue(answer(ceo, "a", say: "Yes", summary, requests: ["r"])?.parts.first?.text.contains("You had started") == true)
        summary.needsPermission = true
        XCTAssertTrue(answer(ceo, "a", say: "Yes", summary, requests: ["r"])?.parts.first?.text.contains("permission") == true)
    }

    func testFitsTheAnswerToTheOptions() {
        let summary = request("Icons visible?", ["Yes, show them (Recommended)", "No"])
        func given(_ say: String) -> QuestionAnswer? {
            CEO.answer(CEOMarks("[answer a]\n[say] \(say)").answers[0], watched("a", requests: ["r"]), summary).1?["q"]
        }
        XCTAssertEqual(given("yes, show them"), QuestionAnswer(picked: ["Yes, show them (Recommended)"]))
        XCTAssertEqual(given("Only the new ones"), QuestionAnswer(text: "Only the new ones"))
        XCTAssertNil(CEO.answer(CEOMarks("[answer a]\n[say] Yes\n[say] No").answers[0], watched("a", requests: ["r"]), summary).1, "one question, two answers")
    }

    func testShowsAndSavesWhatItAnswered() {
        let ceo = makeCEO()
        ceo.ledger.take("a", title: icons.title, entry: nil)
        let reply = CEOMarks("[answer a]\n[asked] Show icons?\n[say] Yes\n[decision] Icons are visible\n[why] They're harmless").answers[0]
        let (set, given) = CEO.answer(reply, watched("a"), T3Work.Summary())
        ceo.passedOn(.init(set: set, given: given ?? [:], own: .init(reply: reply, about: watched("a"))), arrived: true, as: nil, trouble: nil)
        XCTAssertEqual(ceo.chat.entries.last?.answered?.items, [.init(asked: "Show icons?", said: "Yes", why: "They're harmless")])
        let decision = ceo.ledger.decisions(in: "a").first
        XCTAssertEqual(decision?.what, "Icons are visible")
        XCTAssertEqual(decision?.by, .ceo)
        XCTAssertEqual(decision?.entry, ceo.chat.entries.last?.id)
        XCTAssertEqual(ceo.ledger.charge(of: "a")?.answers, 1)
    }

    func testAnAnswerThatDidNotArriveComesToYou() {
        let ceo = makeCEO()
        ceo.ledger.take("a", title: icons.title, entry: nil)
        let reply = CEOMarks("[answer a]\n[asked] Show icons?\n[say] Yes").answers[0]
        let (set, given) = CEO.answer(reply, watched("a"), T3Work.Summary())
        ceo.passedOn(.init(set: set, given: given ?? [:], own: .init(reply: reply, about: watched("a"))), arrived: false, as: nil, trouble: "It was offline.")
        XCTAssertTrue(ceo.message?.parts.first?.text.contains("It was offline.") == true)
        XCTAssertTrue(ceo.ledger.decisions(in: "a").isEmpty)
    }

    // MARK: The one call that's allowed

    func testOnlyTheExactCallIsAllowedAndOnlyOnce() throws {
        let call = try AllowedCall(tool: "t3_thread_send", arguments: ["threadId": "a", "message": "It's \"fine\""])
        let file = URL(fileURLWithPath: String(try XCTUnwrap(call.command.components(separatedBy: "'").first { $0.hasSuffix(".json") })))
        func check(_ tool: String, _ input: [String: Any]) throws -> Int32 {
            AllowedCall.check(try JSONSerialization.data(withJSONObject: ["tool_name": tool, "tool_input": input]), against: file)
        }
        XCTAssertEqual(try check("mcp__t3-code__t3_thread_send", ["threadId": "b", "message": "It's \"fine\""]), 2)
        XCTAssertEqual(try check("mcp__t3-code__t3_thread_launch", ["threadId": "a", "message": "It's \"fine\""]), 2)
        XCTAssertEqual(try check("mcp__t3_code__t3_thread_send", ["threadId": "a", "message": "It's \"fine\""]), 0)
        XCTAssertEqual(try check("mcp__t3_code__t3_thread_send", ["threadId": "a", "message": "It's \"fine\""]), 2, "once")
        XCTAssertTrue(call.command.hasSuffix("|| exit 2"), "blocks when the check itself fails")
    }

    func testTheProvidersRunTheCheckAndTheWriterHasNoTools() throws {
        let claude = try CEOProvider.claude.arguments(.passOn(tool: "t3_thread_send", check: "'/a b' x || exit 2"), model: "m", instructions: "", images: [])
        XCTAssertTrue(claude.contains(#"{"hooks":{"PreToolUse":[{"hooks":[{"command":"'/a b' x || exit 2","type":"command"}],"matcher":".*"}]}}"#), "\(claude)")
        let codex = try CEOProvider.codex.arguments(.passOn(tool: "t3_thread_send", check: "'/a b' x"), model: "m", instructions: "", images: [])
        XCTAssertTrue(codex.contains(#"hooks.PreToolUse=[{matcher=".*",hooks=[{type="command",command="'/a b' x"}]}]"#))
        XCTAssertFalse(try CEOProvider.claude.arguments(.write, model: "m", instructions: "", images: []).contains("--mcp-config"))
        XCTAssertFalse(try CEOProvider.codex.arguments(.write, model: "m", instructions: "", images: []).contains { $0.contains("mcp_servers") })
        let look = try CEOProvider.claude.arguments(.look, model: "m", instructions: "", images: [])
        XCTAssertTrue(look.contains("mcp__t3-code__t3_thread_send") && look.firstIndex(of: "mcp__t3-code__t3_thread_send")! > look.firstIndex(of: "--disallowedTools")!)
    }

    func testTheQuestionSaysWhereItIsInCharge() {
        let ledger = Ledger(file: nil)
        let agents = ["t3:a": Store.LinkedAgent(agent: makeAgent("t3:a", name: icons.title, kind: .t3), pr: nil)]
        XCTAssertFalse(CEO.question(about: ["t3:a": .finished], agents, [:], chat: [], ledger: ledger).contains("[answer"))
        ledger.take("a", title: icons.title, entry: nil)
        ledger.add(Decision(thread: "a", title: "A", by: .you, what: "The name stays hidden"))
        let text = CEO.question(about: ["t3:a": .finished], agents, [:], chat: [], ledger: ledger)
        for part in ["THE USER PUT YOU IN CHARGE", "[answer <the thread's id>]", "d1, by the user: The name stays hidden"] { XCTAssertTrue(text.contains(part), part) }
    }
}
