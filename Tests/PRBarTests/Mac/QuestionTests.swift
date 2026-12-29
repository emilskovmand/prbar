import XCTest
@testable import PRBar

final class QuestionTests: XCTestCase {
    private let color = QuestionSet.Question(id: "c", text: "Which color?", options: [.init(label: "Blue (Recommended)", description: "Calm"), .init(label: "Green")])
    private let sides = QuestionSet.Question(id: "s", text: "Which sides?", options: [.init(label: "Left"), .init(label: "Right")], allowsSeveral: true)
    private var sent: [(set: QuestionSet, answers: [String: QuestionAnswer])] = []

    private func set(_ questions: QuestionSet.Question..., request: Bool = true) -> QuestionSet {
        QuestionSet(id: "r1", threadID: "a", title: "Sync", questions: questions, isRequest: request)
    }

    private func answers() -> Answers {
        let answers = Answers()
        answers.deliver = { [weak self] in self?.sent.append(($0, $1)) }
        return answers
    }

    func testOneQuestionIsSentWithAClickAndOnlyOnce() {
        let answers = answers(), set = set(color)
        XCTAssertTrue(sent.isEmpty, "nothing goes by itself")
        answers.pick(color.options[1], for: color, in: set)
        answers.pick(color.options[0], for: color, in: set)
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent[0].answers["c"]?.picked, ["Green"])
        XCTAssertEqual(answers.left(set), 0)
        answers.delivered(set.id)
        answers.send(set)
        XCTAssertEqual(sent.count, 1)
    }

    func testSeveralQuestionsAreSentTogetherAfterYouLookedThemOver() {
        let answers = answers(), set = set(color, sides)
        answers.pick(color.options[1], for: color, in: set)
        XCTAssertEqual(answers.draft(set).step, 1)
        answers.send(set)
        XCTAssertTrue(sent.isEmpty, "not all answered")
        answers.goOn(set)
        XCTAssertEqual(answers.draft(set).step, 1, "nothing picked yet")
        answers.pick(sides.options[1], for: sides, in: set)
        answers.pick(sides.options[0], for: sides, in: set)
        answers.goOn(set)
        XCTAssertEqual(answers.draft(set).step, 2)
        XCTAssertTrue(sent.isEmpty, "waits for Send")
        answers.go(to: 0, in: set)
        answers.write("Purple, please", for: color, in: set)
        answers.go(to: 2, in: set)
        answers.send(set)
        let (tool, arguments) = CEO.passOnCall(set, sent[0].answers)
        XCTAssertEqual(tool, "t3_pending_request")
        XCTAssertEqual(arguments["answers"] as? NSDictionary, ["c": "Purple, please", "s": ["Right", "Left"]])
        XCTAssertEqual(arguments["requestId"] as? String, "r1")
    }

    func testRecommendedOnesAreFilledInButNotSent() {
        let answers = answers(), set = set(color, sides)
        answers.useRecommended(set)
        XCTAssertEqual(answers.draft(set).answers["c"]?.picked, ["Blue (Recommended)"], "the agent's own wording goes back")
        XCTAssertEqual(answers.draft(set).answers["c"]?.shown, "Blue")
        XCTAssertEqual(answers.draft(set).step, 1, "this one has no recommendation")
        XCTAssertTrue(sent.isEmpty)
    }

    func testAnsweredInT3CodeClosesIt() {
        let answers = answers(), set = set(color)
        answers.closed(set.id, with: ["c": QuestionAnswer(text: "Green")])
        XCTAssertEqual(answers.draft(set).status, .answeredElsewhere)
        XCTAssertEqual(answers.draft(set).answers["c"]?.shown, "Green")
        answers.pick(color.options[0], for: color, in: set)
        XCTAssertTrue(sent.isEmpty, "can't be answered twice")
    }

    func testAFailedAnswerCanBeSentAgain() {
        let answers = answers(), set = set(color)
        answers.pick(color.options[1], for: color, in: set)
        answers.failed(set.id, "No connection")
        XCTAssertEqual(answers.draft(set).answers["c"]?.picked, ["Green"])
        answers.send(set)
        XCTAssertEqual(sent.count, 2)
    }

    func testWhatTheAgentGotIsCompared() {
        let set = set(color, sides)
        let mine = ["c": QuestionAnswer(picked: ["Green"]), "s": QuestionAnswer(picked: ["Left", "Right"])]
        XCTAssertTrue(CEO.matches(set, mine, ["c": QuestionAnswer(text: "Green"), "s": QuestionAnswer(picked: ["Right", "Left"])]))
        XCTAssertFalse(CEO.matches(set, mine, ["c": QuestionAnswer(text: "Blue"), "s": QuestionAnswer(picked: ["Right", "Left"])]))
        XCTAssertFalse(CEO.matches(set, mine, ["c": QuestionAnswer(text: "Green")]))
    }

    func testQuestionsTheCEOFoundInAnAgentsText() throws {
        let watched = ["a", "b"].map { CEONews.Watched(agent: "t3:\($0)", title: "Thread \($0)", since: Date()) }
        let news = CEONews(answer: """
            [thread a]
            It's ready.
            [question] Review #4 or merge it?
            [option] Review first (Recommended) | Finds slips
            - [option] Merge now
            [thread b]
            Pick a color.
            [question] ignored, since the agent's own questions are shown
            """, about: watched, asked: ["t3:b": set(color)], permissions: ["t3:a"])
        let first = try XCTUnwrap(news.parts.first?.questions)
        XCTAssertEqual(news.parts.map(\.text), ["It's ready.", "Pick a color."])
        XCTAssertEqual(first.questions.map(\.text), ["Review #4 or merge it?"])
        XCTAssertEqual(first.questions[0].options, [.init(label: "Review first (Recommended)", description: "Finds slips"), .init(label: "Merge now")])
        XCTAssertFalse(first.isRequest)
        XCTAssertEqual(news.parts[0].needsPermission, true)
        XCTAssertEqual(news.parts[1].questions?.id, "r1")

        let (tool, arguments) = CEO.passOnCall(first, ["0": QuestionAnswer(picked: ["Review first (Recommended)"])])
        XCTAssertEqual(tool, "t3_thread_send")
        XCTAssertEqual(arguments["message"] as? String, "The user answered your question in PRBar:\n\nReview #4 or merge it?\n→ Review first")
    }

    func testTheMessageKeepsYourAnswer() throws {
        let dir = try TemporaryDirectory()
        let file = dir.url.appendingPathComponent("chat.json")
        let ceo = CEO(file: file)
        let about = CEONews.Watched(agent: "t3:a", title: "Sync", since: Date(timeIntervalSince1970: 1_798_000_000))
        ceo.receive(CEONews(parts: [.init(text: "Pick one.", about: [about], questions: set(color))]))
        ceo.passedOn(.init(set: set(color), given: ["c": QuestionAnswer(picked: ["Green"])]), arrived: true, as: ["c": QuestionAnswer(text: "Green")], trouble: nil)
        XCTAssertEqual(ceo.chat.entries.last?.news?.parts[0].outcome, .answered)
        XCTAssertEqual(ceo.unreadCount, 0)
        XCTAssertTrue(ceo.chat.told?.contains { $0.contains("Which color? → Green") } == true)
        let again = CEO(file: file)
        XCTAssertEqual(again.answers.draft(set(color)).answers["c"]?.shown, "Green", "also after a restart")
    }
}
