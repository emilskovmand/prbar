import XCTest
@testable import PRBar
@testable import PRBarCore

final class CEOTests: XCTestCase {
    private func events(_ line: String) -> [CEOSession.Event] { CEOSession.events(in: Data(line.utf8)) }

    func testReadsClaudesStream() {
        XCTAssertEqual(events(#"{"type":"system","subtype":"init","mcp_servers":[{"name":"t3-code","status":"needs-auth"}]}"#), [.tools(status: "needs-auth")])
        XCTAssertEqual(events(#"{"type":"assistant","message":{"content":[{"type":"thinking","thinking":""},{"type":"text","text":"ok"}]}}"#), [.reply("ok")])
        XCTAssertEqual(events(#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"mcp__t3-code__t3_thread_send","input":{"threadId":"a","message":"hi"}}]}}"#),
                       [.toolCall(id: "t1", name: "mcp__t3-code__t3_thread_send", input: .init(threadId: "a"))])
        XCTAssertEqual(events(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","is_error":true,"content":[{"type":"text","text":"no"}]}]}}"#),
                       [.toolResult(id: "t1", failed: true, text: "no")])
        XCTAssertEqual(events(#"{"type":"result","subtype":"success","is_error":false,"result":"ok"}"#), [.finished])
        XCTAssertEqual(events(#"{"type":"result","is_error":true,"result":"Out of credits"}"#), [.failure("Out of credits"), .finished])
        XCTAssertEqual(events(#"{"type":"assistant","message":{"model":"claude-opus-5-6","content":[{"type":"text","text":"ok"}]}}"#), [.model("claude-opus-5-6"), .reply("ok")])
        XCTAssertEqual(events(#"{"type":"assistant","message":{"model":"<synthetic>","content":[]}}"#), [])
        XCTAssertEqual(events(#"{"type":"user","message":{"content":"plain"}}"#), [])
        XCTAssertEqual(events("not json"), [])
    }

    func testShowsWhatItDidToTheAgents() {
        let ceo = CEO(file: nil)
        ceo.handle(.tools(status: "connected"))
        ceo.handle(.toolCall(id: "1", name: "mcp__t3-code__t3_thread_list", input: .init()))
        ceo.handle(.toolCall(id: "2", name: "mcp__t3-code__t3_thread_launch", input: .init(title: "Review the fix")))
        ceo.handle(.toolResult(id: "2", failed: false, text: #"{"threadId": "new", "status": "preparing"}"#))
        ceo.handle(.toolCall(id: "3", name: "mcp__t3-code__t3_thread_launch", input: .init(title: "Another")))
        ceo.handle(.toolResult(id: "3", failed: true, text: "no such project"))
        ceo.handle(.toolCall(id: "4", name: "mcp__t3-code__t3_pending_request", input: .init(action: "list")))
        ceo.handle(.reply("Started it."))
        XCTAssertEqual(ceo.chat.entries.map(\.content), [
            .action(.init(kind: .started, target: "Review the fix")),
            .action(.init(kind: .started, target: "Another", failed: true)),
            .reply("Started it."),
        ])
        XCTAssertEqual(ceo.chat.started, ["t3:new"])
        XCTAssertEqual(ceo.connection, .ready)
    }

    /// Without T3's tools it could only guess, so its answer isn't shown and PRBar asks you to connect.
    func testAsksToConnectBeforeAnswering() {
        let ceo = CEO(file: nil)
        ceo.handle(.tools(status: "needs-auth"))
        ceo.handle(.reply("I can't see any agents."))
        XCTAssertEqual(ceo.connection, .needed)
        XCTAssertTrue(ceo.chat.entries.isEmpty)
    }

    func testAMessageWaitsUntilTheCEOIsConnected() {
        let ceo = CEO(file: nil)
        ceo.handle(.tools(status: "needs-auth"))
        ceo.draft = "Stop everything"
        ceo.send()
        XCTAssertFalse(ceo.working)
        XCTAssertEqual(ceo.queued, ["Stop everything"])
    }

    func testSaysWhenAnotherModelAnswered() {
        let ceo = CEO(file: nil)
        ceo.handle(.model("claude-opus-5-6"))
        XCTAssertNil(ceo.error)
        ceo.handle(.model("claude-opus-5-5"))
        XCTAssertEqual(ceo.error, "This answer came from claude-opus-5-5 instead of claude-opus-5-6")
    }

    func testReadsTheConnectionStatus() {
        XCTAssertEqual(T3Connection.status(in: "t3-code:\n  Scope: Local\n  Status: ✔ Connected\n"), .approved)
        XCTAssertEqual(T3Connection.status(in: "t3-code:\n  Status: ! Needs authentication\n"), .needed)
        XCTAssertEqual(T3Connection.status(in: "t3-code:\n  Status: ✘ Failed to connect\n  Issue: ECONNREFUSED\n"), .unreachable)
    }

    func testChatIsKeptBetweenLaunches() throws {
        let dir = try TemporaryDirectory()
        let file = dir.url.appendingPathComponent("chat.json")
        let chat = CEO.Chat(begun: true, entries: [.init(content: .you("Hi")), .init(content: .action(.init(kind: .sent, target: "x")))], started: ["t3:a"])
        try JSONEncoder().encode(chat).write(to: file)
        XCTAssertEqual(CEO(file: file).chat, chat)
    }

    func testEditedInstructionsAreKept() throws {
        let dir = try TemporaryDirectory()
        let folder = dir.url.appendingPathComponent("CEO")
        try CEO.writeInstructions(to: folder)
        let file = folder.appendingPathComponent(CEO.instructionsName)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), CEO.instructions)

        try Data("Mine".utf8).write(to: file)
        try CEO.writeInstructions(to: folder)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "Mine")
    }
}
