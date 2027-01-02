import XCTest
@testable import PRBar
@testable import PRBarCore

final class CEOTests: XCTestCase {
    private func events(_ line: String, _ provider: CEOProvider = .claude) -> [CEOSession.Event] { provider.events(in: Data(line.utf8)) }

    func testReadsClaudesStream() {
        XCTAssertEqual(events(#"{"type":"system","subtype":"init","mcp_servers":[{"name":"t3-code","status":"needs-auth"}]}"#), [.tools(status: "needs-auth")])
        XCTAssertEqual(events(#"{"type":"assistant","message":{"content":[{"type":"thinking","thinking":""},{"type":"text","text":"ok"}]}}"#), [.reply("ok")])
        XCTAssertEqual(events(#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"mcp__t3-code__t3_thread_send","input":{"threadId":"a","message":"hi"}}]}}"#),
                       [.toolCall(id: "t1", name: "mcp__t3-code__t3_thread_send", input: .init(threadId: "a", message: "hi"))])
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
        XCTAssertEqual(ceo.queued, [CEO.Message(text: "Stop everything")])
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

    /// A chat saved before the CEO could write on its own still opens.
    func testOldChatsStillOpen() throws {
        let dir = try TemporaryDirectory()
        let file = dir.url.appendingPathComponent("chat.json")
        try Data(#"{"session":"s","begun":true,"entries":[{"id":"1","content":{"you":{"_0":"Hi"}}}],"started":["t3:a"]}"#.utf8).write(to: file)
        let ceo = CEO(file: file)
        XCTAssertEqual(ceo.chat.session, "s")
        XCTAssertEqual(ceo.chat.entries.map(\.content), [.you("Hi")])
        XCTAssertEqual(ceo.unreadCount, 0)
    }

    func testAMessageOnItsOwnIsUnreadUntilYouHaveSeenIt() throws {
        let dir = try TemporaryDirectory()
        let file = dir.url.appendingPathComponent("chat.json")
        let ceo = CEO(file: file)
        ceo.receive(news("Approve the push in **Sync**."))
        XCTAssertEqual(ceo.unreadCount, 1)
        XCTAssertEqual(ceo.latestUnread, "Approve the push in **Sync**.")
        XCTAssertEqual(ceo.chat.entries.last?.unprompted, true)
        XCTAssertEqual(ceo.chat.told, ["Approve the push in **Sync**."], "its chat hears about it with your next message")

        let reopened = CEO(file: file)
        XCTAssertEqual(reopened.unreadCount, 1, "kept when PRBar restarts")
        reopened.markRead()
        XCTAssertEqual(reopened.unreadCount, 0)
        XCTAssertEqual(CEO(file: file).unreadCount, 0)
    }

    func testReadsWhetherThereIsSomethingToTellYou() {
        XCTAssertNil(CEO.messageToYou("NOTHING"))
        XCTAssertNil(CEO.messageToYou("Both just finished.\n\n**NOTHING.**\n"))
        XCTAssertNil(CEO.messageToYou("  "))
        XCTAssertEqual(CEO.messageToYou("Approve the push.\n"), "Approve the push.")
        XCTAssertEqual(CEO.messageToYou("There is NOTHING left to review but the PR."), "There is NOTHING left to review but the PR.")
    }

    func testTheQuestionSaysWhatStopped() {
        let agents = ["t3:a", "t3:b"].map { id in
            let base = makeAgent(id, kind: .t3, state: .idle)
            return (id, Store.LinkedAgent(agent: base, pr: id == "t3:a" ? makePR(7) : nil))
        }
        let summary = T3Work.Summary(latest: "Two ways to do it.", questions: [QuestionSet(id: "r", threadID: "a", title: "A", questions: [.init(id: "1", text: "Which lock?", options: [.init(label: "Row"), .init(label: "Table")])], isRequest: true)])
        let text = CEO.question(about: ["t3:a": .needsYou, "t3:b": .finished], Dictionary(uniqueKeysWithValues: agents), ["a": summary],
                                chat: [.init(content: .you("Leave Sync alone"))])
        for part in ["(thread:a), PR #7", "Asks the user: Which lock?", "Options: Row | Table", "Its last message: Two ways", "(thread:b)", "Finished its turn.", "User: Leave Sync alone"] {
            XCTAssertTrue(text.contains(part), part)
        }
    }

    func testTheQuestionSaysWhatAnAgentWaitsFor() {
        func pr(_ number: Int, own: Bool) -> AgentWait {
            AgentWait(.pullRequest(.init(repo: "Acme/shop", number: number, title: "Budgets", url: URL(string: "https://github.com/acme/shop/pull/\(number)")!, isOwn: own, isReady: !own)))
        }
        var waiting = makeAgent("t3:a", name: "Follow-up", kind: .t3)
        waiting.waits = [pr(1, own: false), pr(2, own: true)]
        var agents = ["t3:a": Store.LinkedAgent(agent: waiting, pr: makePR(2)), "t3:b": Store.LinkedAgent(agent: makeAgent("t3:b", name: "Budgets first", kind: .t3), pr: makePR(1))]
        let text = CEO.question(about: ["t3:a": .finished], agents, [:], chat: [])
        XCTAssertTrue(text.contains("Finished its turn, but isn't done."), text)
        XCTAssertTrue(text.contains("Waiting for #1 (Budgets), a pull request that isn't its own. It belongs to [Budgets first](thread:b), which isn't working right now. Its checks pass and it can be merged, so it seems to wait for the user's go-ahead."), text)
        XCTAssertTrue(text.contains("Watching #2 (Budgets), its own pull request.\n"), text)

        agents["t3:b"] = Store.LinkedAgent(agent: makeAgent("t3:b", name: "Budgets first", kind: .t3, state: .working), pr: makePR(1))
        XCTAssertFalse(CEO.question(about: ["t3:a": .finished], agents, [:], chat: []).contains("the user's go-ahead."), "somebody is still working on it")
    }

    func testYourInstructionsGoOnTopAndAreKept() throws {
        XCTAssertEqual(CEOInstructions.full(yours: " \n"), CEOInstructions.standard)
        XCTAssertTrue(CEOInstructions.full(yours: "Answer in Danish.").hasPrefix(CEOInstructions.standard))
        XCTAssertTrue(CEOInstructions.full(yours: "Answer in Danish.").hasSuffix("Answer in Danish."))

        let dir = try TemporaryDirectory()
        let file = dir.url.appendingPathComponent("chat.json")
        CEO(file: file).saveInstructions("Answer in Danish.")
        XCTAssertEqual(CEO(file: file).instructions, "Answer in Danish.")
        CEO(file: file).saveInstructions("")
        XCTAssertEqual(CEO(file: file).instructions, "")
    }

    func testAnEditedOldInstructionsFileStays() throws {
        let dir = try TemporaryDirectory()
        let old = dir.url.appendingPathComponent("CLAUDE.md")
        try Data("Mine".utf8).write(to: old)
        CEOInstructions.removeOldFile(in: dir.url)
        XCTAssertEqual(try String(contentsOf: old, encoding: .utf8), "Mine")
    }

    func testQuotesAndImagesGoWithTheMessage() throws {
        let dir = try TemporaryDirectory()
        let ceo = CEO(file: dir.url.appendingPathComponent("chat.json"))
        ceo.handle(.tools(status: "needs-auth"))  // so nothing is really sent
        ceo.draft = "Half a thought"
        ceo.quote("First line\nsecond line")
        ceo.quote("First line\nsecond line")
        ceo.quote("Another")
        XCTAssertEqual(ceo.draft, "Half a thought", "what you typed stays")
        XCTAssertEqual(ceo.quotes, ["First line\nsecond line", "Another"])
        ceo.removeQuote("Another")

        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        ceo.add([bitmap.tiffRepresentation!])
        let image = try XCTUnwrap(ceo.images.first)
        XCTAssertEqual(image.pathExtension, "png", "saved as a type Claude reads")
        XCTAssertEqual((CEOImages.block(for: image)?["source"] as? [String: Any])?["media_type"] as? String, "image/png")
        ceo.send()
        let sent = try XCTUnwrap(ceo.queued.first)
        XCTAssertEqual(sent.prompt, """
            [The user quotes this from the chat:]
            > First line
            > second line

            [The user added an image. It's saved at \(image.path)]

            Half a thought
            """)
        XCTAssertTrue(ceo.quotes.isEmpty && ceo.images.isEmpty && ceo.draft.isEmpty)
    }

    func testAFileThatIsNoImageIsRefused() throws {
        let dir = try TemporaryDirectory()
        let ceo = CEO(file: dir.url.appendingPathComponent("chat.json"))
        ceo.add([Data("not a picture".utf8)])
        XCTAssertTrue(ceo.images.isEmpty)
        XCTAssertNotNil(ceo.error)
        XCTAssertFalse(ceo.canSend)
    }

    func testPastingTextStaysText() {
        let pasteboard = NSPasteboard(name: .init("prbar-test-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("hello", forType: .string)
        XCTAssertNil(CEOImages.images(on: pasteboard))
        pasteboard.setData(Data([1]), forType: .png)
        XCTAssertNil(CEOImages.images(on: pasteboard), "text that comes with a picture of itself")
        pasteboard.clearContents()
        pasteboard.setData(Data([1]), forType: .png)
        XCTAssertEqual(CEOImages.images(on: pasteboard), [Data([1])])
    }

    func testDroppedFilesAndPictures() async throws {
        let dir = try TemporaryDirectory()
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let png = bitmap.representation(using: .png, properties: [:])!
        let file = dir.url.appendingPathComponent("shot.png")
        try png.write(to: file)
        // Finder gives the file's address, a browser the picture itself.
        let fromFinder = NSItemProvider(object: file as NSURL)
        let fromBrowser = NSItemProvider(item: png as NSData, typeIdentifier: "public.png")
        let images = await droppedImages([fromFinder, fromBrowser, NSItemProvider(object: "text" as NSString)])
        XCTAssertEqual(images, [png, png])
    }

    private let since = Date(timeIntervalSince1970: 1_798_000_000)

    private func news(_ text: String, _ agent: String = "t3:a") -> CEONews {
        CEONews(parts: [.init(text: text, about: [.init(agent: agent, title: "Sync", since: since)])])
    }

    private func settled(_ agent: String, _ outcome: CEONews.Outcome) -> CEONews.Watched {
        .init(agent: agent, title: "Sync", since: since, outcome: outcome)
    }

    func testReadsOnePartPerAgent() {
        let watched = ["a", "b", "c"].map { CEONews.Watched(agent: "t3:\($0)", title: "Thread \($0)", since: since) }
        let marked = CEONews(answer: "Two things.\n[thread a]\nApprove the push.\n\n**[thread b]**\nBlue or green?\nSay which.", about: watched)
        XCTAssertEqual(marked.parts.map(\.text), ["Two things.\n\nApprove the push.", "Blue or green?\nSay which."])
        XCTAssertEqual(marked.parts.map { $0.about.map(\.agent) }, [["t3:a"], ["t3:b"]])
        let named = CEONews(answer: "Answer Thread c.", about: watched)
        XCTAssertEqual(named.parts.map { $0.about.map(\.agent) }, [["t3:c"]], "without a mark it's about the agent it names")
        XCTAssertEqual(CEONews(answer: "Look at them.", about: watched).parts.map(\.about.count), [3])
    }

    private func question(_ id: String, _ agent: String) -> QuestionSet {
        QuestionSet(id: id, threadID: agent, title: "Thread \(agent)", questions: [.init(id: "1", text: "Go on?")], isRequest: true)
    }

    private func thread(_ id: String) -> CEONews.Watched { .init(agent: "t3:\(id)", title: "Thread \(id)", since: since) }

    func testSeveralAgentsThatStopAtOnceGetAMessageEach() {
        let answer = """
            [thread a]
            [Thread a](thread:a) stopped on an error.
            [question] Should it go on?
            [option] Yes | It starts again
            [option] No
            [thread b]
            [Thread b](thread:b) asks for a colour.
            [thread c]
            [Thread c](thread:c) needs a permission.
            [thread d]
            [Thread d](thread:d) is done, and can be merged.
            """
        let ceo = CEO(file: nil)
        ceo.receive(CEONews(answer: answer, about: ["a", "b", "c", "d"].map(thread), asked: ["t3:b": question("b1", "b")], permissions: ["t3:c"]))
        func news(_ i: Int) -> CEONews? { ceo.chat.entries[i].news }

        XCTAssertEqual(ceo.chat.entries.count, 4)
        XCTAssertEqual(ceo.unreadCount, 4, "the panel and the menu bar count each of them")
        XCTAssertEqual(ceo.latestUnread, "[Thread d](thread:d) is done, and can be merged.")
        XCTAssertEqual((0..<4).map { news($0)?.parts.map { $0.about.map(\.threadID) } }, [[["a"]], [["b"]], [["c"]], [["d"]]])
        XCTAssertEqual((0..<4).map { news($0)?.parts[0].questions?.threadID }, ["a", "b", nil, nil], "each with its own questions")
        XCTAssertEqual((0..<4).map { news($0)?.parts[0].needsPermission }, [nil, nil, true, nil])
        for (entry, id) in zip(ceo.chat.entries, ["a", "b", "c", "d"]) {
            guard case .reply(let text) = entry.content else { return XCTFail("not a message") }
            XCTAssertEqual(["a", "b", "c", "d"].filter { Threads.links(text, to: $0) }, [id])
        }

        // Dealing with one leaves the others as they are.
        ceo.apply([settled("t3:b", .answered)])
        XCTAssertEqual((0..<4).map { news($0)?.isHandled }, [false, true, false, false])
        XCTAssertEqual(ceo.unreadCount, 3)
        let rows = ChatRow.rows(of: ceo.chat.entries)
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows[1], .handled([ceo.chat.entries[1]]), "folds on its own")
        XCTAssertEqual(rows[0], .entry(ceo.chat.entries[0]))
        ceo.apply([settled("t3:a", .answered), settled("t3:d", .merged)])
        XCTAssertEqual(ChatRow.rows(of: ceo.chat.entries)[1], .entry(ceo.chat.entries[2]), "the one that still needs you stays in view")
    }

    func testAPartNeverGoesWithANeighbour() {
        let watched = ["a", "b"].map(thread), others = [thread("c")]
        func read(_ answer: String) -> CEONews { CEONews(answer: answer, about: watched, others: others, asked: ["t3:a": question("a1", "a")]) }
        let other = read("[thread c]\nThread c waits too.\n[thread a]\nAnswer it.\n[thread gone]\nClosed by now.")
        XCTAssertEqual(other.parts.map(\.text), ["Thread c waits too.", "Answer it.", "Closed by now."])
        XCTAssertEqual(other.parts.map { $0.about.map(\.threadID) }, [["c"], ["a"], []], "one it wasn't asked about isn't about the others")
        XCTAssertEqual(other.parts.map { $0.questions?.id }, [nil, "a1", nil])
        XCTAssertEqual(other.messages.count, 3)
        let opening = read("[Thread c](thread:c) is first.\n[thread a]\nAnswer it.")
        XCTAssertEqual(opening.parts.map { $0.about.map(\.threadID) }, [["c"], ["a"]])
        let linked = read("[thread gone]\n[Thread c](thread:c) waits.")
        XCTAssertEqual(linked.parts.map { $0.about.map(\.threadID) }, [["c"]])
    }

    func testThreadsThatDependOnEachOtherShareAMessage() {
        let watched = ["a", "b", "c"].map(thread)
        let together = CEONews(answer: "[thread a + b]\nMerge a, then b.\n[thread c]\nLook.\n[thread c]\nAnd this.", about: watched, permissions: ["t3:b"])
        XCTAssertEqual(together.messages.map { $0.parts.map { $0.about.map(\.threadID) } }, [[["b", "a"]], [["c"], ["c"]]], "one message per thread")
        XCTAssertEqual(together.parts.first?.needsPermission, true)
        let both = CEONews(answer: "[thread a + b]\nAnswer them.", about: watched, asked: ["t3:a": question("a1", "a"), "t3:b": question("b1", "b")])
        XCTAssertEqual(both.messages.map { $0.parts[0].questions?.id }, ["a1", "b1"], "no agent's question gets lost")
    }

    /// One thread's message can have two parts, and chats from before 0.1.74 have messages about several threads.
    func testAMessageIsHandledWhenAllOfItIs() {
        let both = CEONews(parts: news("Approve it.", "t3:a").parts + news("Blue or green?", "t3:b").parts)
        let old = CEO.Entry(content: .reply(both.text), unprompted: true, news: both)
        let ceo = CEO(file: nil, chat: CEO.Chat(entries: [old], unread: [old.id], told: [both.text]))
        ceo.apply([settled("t3:a", .approved)])
        XCTAssertEqual(ceo.chat.entries.map { $0.news?.parts.map(\.outcome) }, [[.approved, nil]])
        XCTAssertEqual(ceo.unreadCount, 1, "the other part still needs you")
        ceo.apply([settled("t3:b", .answered)])
        XCTAssertEqual(ceo.chat.entries.last?.news?.isHandled, true)
        XCTAssertEqual(ceo.unreadCount, 0)
        XCTAssertEqual(ceo.chat.entries.last?.content, .reply("Approve it.\n\nBlue or green?"), "the text stays")
        XCTAssertEqual(ceo.chat.told?.count, 3, "the message, and that both parts were dealt with")
    }

    func testWhatWasDealtWithMeanwhileIsNotSent() {
        let ceo = CEO(file: nil)
        var both = CEONews(parts: news("Approve it.", "t3:a").parts + news("Blue or green?", "t3:b").parts)
        both.parts[0].about[0].outcome = .approved
        ceo.receive(both)
        XCTAssertEqual(ceo.chat.entries.map(\.content), [.reply("Blue or green?")])
        both.parts[1].about[0].outcome = .answered
        ceo.receive(both)
        XCTAssertEqual(ceo.chat.entries.count, 1)
    }

    func testTheOpenChatGoesAlongUntilYouTakeItOff() throws {
        let ceo = CEO(file: nil)
        ceo.handle(.tools(status: "needs-auth"))  // so nothing is really sent
        ceo.openInT3 = OpenChat(place: .t3, agent: "t3:a", title: "In T3", project: "shop")
        ceo.openInPRBar = OpenChat(place: .prbar, agent: "t3:b", title: "In PRBar", project: "shop", shot: "/tmp/x.png")
        ceo.draft = "Merge this one"
        ceo.send()
        ceo.openInPRBar = nil
        XCTAssertEqual(ceo.queued.first?.open?.title, "In PRBar", "what was open when you sent it")
        XCTAssertEqual(ceo.queued.first?.prompt, """
            [From PRBar, not the user: the user had "In PRBar" open in PRBar when they sent this (T3 Code thread b, project shop), showing its screenshot /tmp/x.png.]

            Merge this one
            """)

        XCTAssertEqual(ceo.open?.title, "In T3")
        ceo.leaveOutOpenChat()
        XCTAssertNil(ceo.open)
        ceo.openInT3 = OpenChat(place: .t3, agent: "t3:c", title: "Another")
        XCTAssertEqual(ceo.open?.title, "Another", "only that one stays off")
        XCTAssertTrue(OpenChat(place: .prbar, agent: "x", title: "Local", source: "CLI").prompt.contains("outside T3 Code (CLI), so you can't reach it"))
    }

    func testReadsCodexsStream() {
        XCTAssertEqual(events(#"{"type":"thread.started","thread_id":"abc"}"#, .codex), [.session("abc"), .tools(status: "connected")])
        XCTAssertEqual(events(#"{"type":"item.completed","item":{"id":"1","type":"agent_message","text":"Let me look","phase":"commentary"}}"#, .codex), [])
        XCTAssertEqual(events(#"{"type":"item.completed","item":{"id":"2","type":"agent_message","text":"Done"}}"#, .codex), [.reply("Done")])
        XCTAssertEqual(events(#"{"type":"item.started","item":{"id":"3","type":"mcp_tool_call","server":"t3-code","tool":"t3_thread_send","arguments":{"threadId":"a"}}}"#, .codex),
                       [.toolCall(id: "3", name: "t3_thread_send", input: .init(threadId: "a"))])
        XCTAssertEqual(events(#"{"type":"item.completed","item":{"id":"3","type":"mcp_tool_call","tool":"t3_thread_send","result":{"content":[{"type":"text","text":"ok"}]},"error":null,"status":"completed"}}"#, .codex),
                       [.toolResult(id: "3", failed: false, text: "ok")])
        XCTAssertEqual(events(#"{"type":"item.completed","item":{"id":"3","type":"mcp_tool_call","result":null,"error":{"message":"no"},"status":"failed"}}"#, .codex),
                       [.toolResult(id: "3", failed: true, text: "")])
        XCTAssertEqual(events(#"{"type":"turn.failed","error":{"message":"You've hit your usage limit"}}"#, .codex), [.failure("You've hit your usage limit"), .finished])
        XCTAssertEqual(CEO.actionKind(tool: "t3_thread_send", action: nil), .sent)
    }

    func testCodexOnlyGetsTheCEOsTools() throws {
        let look = try CEOProvider.codex.arguments(.look, model: "m", instructions: "Say \"hi\"\n", images: [], server: "http://x/mcp")
        XCTAssertTrue(look.contains(#"mcp_servers.t3-code.enabled_tools=["t3_thread_list","t3_thread_read","t3_project_list"]"#))
        XCTAssertTrue(look.contains(#"mcp_servers.t3-code.url="http://x/mcp""#), "no escaped slashes, which TOML doesn't know")
        XCTAssertTrue(look.contains(#"developer_instructions="Say \"hi\"\n""#))
        XCTAssertTrue(look.contains("--ephemeral") && look.contains("--ignore-user-config") && look.contains("features.shell_tool=false"))
        let resumed = try CEOProvider.codex.arguments(.chat(session: "abc", resuming: true), model: "m", instructions: "", images: [URL(fileURLWithPath: "/tmp/a.png")])
        XCTAssertEqual(Array(resumed.prefix(5)), ["codex", "exec", "resume", "--image", "/tmp/a.png"])
        XCTAssertEqual(Array(resumed.suffix(2)), ["abc", "-"])
        XCTAssertFalse(resumed.contains { $0.contains("enabled_tools") })
    }

    func testSaysWhyAProviderDidNotWork() {
        XCTAssertNil(CEOProvider.codex.problem(status: 0, killed: false, errors: "WARN noise"))
        XCTAssertNil(CEOProvider.codex.problem(status: 15, killed: true, errors: ""), "you stopped it")
        XCTAssertEqual(CEOProvider.codex.problem(status: 1, killed: false, errors: #"WARN reason="authentication required; sign in"\nError: required MCP servers failed to initialize"#), .needsApproval)
        XCTAssertEqual(CEOProvider.codex.problem(status: 1, killed: false, errors: "Error: required MCP servers failed to initialize"), .unreachable)
        XCTAssertEqual(CEOProvider.codex.problem(status: 1, killed: false, errors: "2026 WARN x\nError: Not logged in. Run `codex login`."), .other("Codex: Not logged in. Run `codex login`."))
        XCTAssertEqual(CEOProvider.codex.problem(status: 127, killed: false, errors: "env: codex"), .other(CEOProvider.codex.notInstalled))
        XCTAssertEqual(T3Connection.codexStatus(in: Data(#"[{"name":"t3-code","auth_status":"not_logged_in"}]"#.utf8)), .needed)
        XCTAssertEqual(T3Connection.codexStatus(in: Data(#"[{"name":"x"},{"name":"t3-code","auth_status":"o_auth"}]"#.utf8)), .approved)
    }

    func testCodexModels() {
        let cache = #"{"models":[{"slug":"b","display_name":"B","visibility":"list","priority":4},{"slug":"h","visibility":"hide","priority":1},{"slug":"gpt-6.3-astra","display_name":"gpt-6.3-astra","visibility":"list","priority":1}]}"#
        XCTAssertEqual(CEOProvider.codexModels(in: Data(cache.utf8)).map(\.name), ["GPT-6.3 Astra", "B"])
        XCTAssertEqual(CEOProvider.codexModels(in: Data("{}".utf8)), [])
    }

    func testAnAgentYouClosedIsNotOpenAnyMore() {
        let ceo = CEO(file: nil)
        let now = Date()
        ceo.openInT3 = OpenChat(place: .t3, agent: "t3:a", title: "A", viewedAt: now - 60)
        ceo.openInPRBar = OpenChat(place: .prbar, agent: "t3:a", title: "A")
        ceo.closedInPRBar(at: now)
        XCTAssertNil(ceo.open, "you just closed it")
        ceo.openInT3?.viewedAt = now + 5
        XCTAssertEqual(ceo.open?.place, .t3, "you looked at it in T3 Code after that")

        ceo.openInPRBar = OpenChat(place: .prbar, agent: "t3:b", title: "B")
        ceo.closedInPRBar(at: now + 10)
        XCTAssertEqual(ceo.open?.agent, "t3:a", "another one still counts")
    }

    func testTheTextBoxGrowsAndThenScrolls() {
        let one = MessageField.height(of: "", width: 280)
        XCTAssertEqual(MessageField.height(of: "short", width: 280), one)
        XCTAssertGreaterThan(MessageField.height(of: "short\n", width: 280), one, "the new line is there before you type on it")
        let long = String(repeating: "a long line of words ", count: 10)
        XCTAssertGreaterThan(MessageField.height(of: long, width: 280), MessageField.height(of: long, width: 600))
        let most = MessageField.height(of: String(repeating: "x\n", count: 8) + "x", width: 280)
        XCTAssertEqual(MessageField.height(of: String(repeating: "x\n", count: 60), width: 280), most)
    }
}
