import XCTest
@testable import HilltopMeet

@MainActor private final class Told: Notifying {
    var shown: [Notice] = [], sent: [Message.ID] = [], notSent: [String?] = []
    func sent(_ message: Message.ID) { sent.append(message) }
    func notSent(_ answer: Answer, why: String?) { notSent.append(why) }
    func ask() {}
    func show(_ notice: Notice) { shown.append(notice) }
    func clear(_ chat: Chat.ID) {}
}

/// Two people and an agent on the real command and a real server on this Mac. Everything is temporary.
/// Set HILLTOP_TEST_HELPER to a built hilltop to run it.
@MainActor final class RealCommandTests: XCTestCase {
    private var helper: URL!, folder: URL!, server: Process?, address = ""

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["HILLTOP_TEST_HELPER"], !path.isEmpty else {
            throw XCTSkip("Set HILLTOP_TEST_HELPER to a built hilltop to run this against a real server.")
        }
        helper = URL(fileURLWithPath: path)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-mac-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try startServer(port: "0")
    }
    override func tearDown() async throws {
        stopServer()
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    private func startServer(port: String, more: [String] = []) throws {
        let p = Process(), out = Pipe()
        p.executableURL = helper
        p.arguments = ["server", "run", "--data", folder.appendingPathComponent("server").path, "--listen", "127.0.0.1:\(port)"] + more
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        try p.run()
        server = p
        struct Up: Decodable { var listening: String }
        let line = out.fileHandleForReading.availableData.split(separator: 0x0A).first ?? Data()
        address = try JSONDecoder().decode(Up.self, from: line).listening
    }
    private func stopServer() { server?.terminate(); server?.waitUntilExit(); server = nil }

    @discardableResult private func run(_ who: String, _ arguments: [String], input: String? = nil) throws -> Data {
        let p = Process(), out = Pipe()
        p.executableURL = helper; p.arguments = ["--profile", folder.appendingPathComponent(who).path, "--json"] + arguments
        let words = Pipe()
        p.standardOutput = out; p.standardInput = input == nil ? FileHandle.nullDevice : words
        try p.run()
        if let input { words.fileHandleForWriting.write(Data(input.utf8)); try words.fileHandleForWriting.close() }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, "\(arguments): \(String(decoding: data, as: UTF8.self))")
        return data
    }
    private func person(_ name: String) async throws -> ChatStore {
        try run(name, ["server", "use", address])
        let store = ChatStore(source: CommandSource(executable: helper, profile: folder.appendingPathComponent(name)))
        store.keep.name = name
        await store.run()
        XCTAssertEqual(store.phase, .ready)
        return store
    }
    private func wait(_ what: String, seconds: Double = 15, line: UInt = #line, until done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try? await Task.sleep(for: .milliseconds(30)) }
        XCTAssertTrue(done(), what, line: line)
    }
    private func talk(_ store: ChatStore) -> [Message] { store.selection.flatMap { store.messages[$0] } ?? [] }

    func testSayHelloAndHearBackInTheThread() async throws {
        let sam = try await person("Sam")
        defer { sam.stop() }
        await sam.start()
        let chat = try XCTUnwrap(sam.selection)
        sam.write("Try the lighthouse turn first.", in: chat); await sam.send()
        try run("Sam", ["bring", chat, "--agent", "Wren"])
        await wait("Wren arrives") { sam.hello(in: chat) != nil }
        let hello = try XCTUnwrap(sam.hello(in: chat))
        XCTAssertEqual(sam.selected?.members.first { $0.name == "Wren" }?.yourAgent, true)
        sam.sayHello(hello, in: chat)
        XCTAssertEqual(sam.keep.drafts[chat], hello.text)
        await sam.send()
        await wait("the greeting is in the chat") { self.talk(sam).last?.mentions?.first?.name == "Wren" }
        let ask = try XCTUnwrap(talk(sam).last)
        try run("Sam", ["send", chat, "--as", "Wren", "--reply", ask.id, "The lighthouse turn."])
        await wait("the answer is in its thread") { self.talk(sam).last?.replies?.from.first?.name == "Wren" }
        XCTAssertNil(sam.selected?.overlooked(in: talk(sam), at: ask.date.addingTimeInterval(65)))
    }

    /// Answered in a notification: in the chat, in a thread, without a server, and once you're no longer in the chat.
    func testAnsweringNotifications() async throws {
        let robin = try await person("Robin"), sam = try await person("Sam"), told = Told()
        defer { robin.stop(); sam.stop() }
        await robin.start()
        let chat = try XCTUnwrap(robin.selection), made = await robin.makeLink(sharingEverything: true)
        await sam.open(link: try XCTUnwrap(made?.url)); await sam.join()
        sam.notifier = told
        // What is said in the very moment Sam joins counts as said before, and notifies nobody.
        try await Task.sleep(for: .seconds(1))
        robin.keep.drafts[chat] = "Play a round?"; await robin.send()
        await wait("Sam hears") { told.shown.count == 1 }
        func answer(_ notice: Notice, _ text: String) -> Answer { Answer(chat: notice.chat, thread: notice.thread, seen: notice.seen, title: notice.title, text: text) }
        var settled = await sam.send(answer(told.shown[0], "In **five** minutes"))
        XCTAssertTrue(settled)
        await wait("Robin has it") { self.talk(robin).last?.text == "In **five** minutes" }
        await wait("and Sam has read what it answers") { sam.selected?.isUnread == false }

        let first = try XCTUnwrap(talk(robin).last { $0.text == "In **five** minutes" })
        robin.reply(to: first.id); robin.keep.drafts[ChatStore.place(chat, first.id)] = "Which track?"; await robin.send(in: first.id)
        await wait("Sam hears of the thread") { told.shown.count == 2 }
        XCTAssertEqual(told.shown[1].thread, first.id)
        settled = await sam.send(answer(told.shown[1], "The new one")); XCTAssertTrue(settled)
        await wait("it is in the thread") { robin.messages[ChatStore.place(chat, first.id)]?.last?.text == "The new one" }
        XCTAssertNotEqual(talk(robin).last?.text, "The new one")

        // Without a server it waits, and goes by itself.
        let port = address.split(separator: ":").last.map(String.init)!
        stopServer()
        let late = answer(told.shown[0], "Or six")
        settled = await sam.send(late)
        XCTAssertFalse(settled); XCTAssertEqual(sam.keep.answers.count, 1); XCTAssertFalse(told.sent.contains(late.id))
        try startServer(port: port)
        await wait("it goes later", seconds: 60) { told.sent.contains(late.id) && sam.keep.answers.isEmpty }
        await wait("Robin has that too", seconds: 60) { self.talk(robin).filter { $0.text == "Or six" }.count == 1 }

        await sam.leave()
        settled = await sam.send(answer(told.shown[0], "Too late")); XCTAssertTrue(settled)
        XCTAssertEqual(told.notSent, ["You left this chat."]); XCTAssertEqual(sam.keep.drafts[chat], "Too late")
    }

    /// An agent asks with pictures, two people answer, one without a server, and the agent closes it.
    func testAQuestion() async throws {
        let robin = try await person("Robin"), sam = try await person("Sam"), told = Told()
        defer { robin.stop(); sam.stop() }
        await robin.start()
        let chat = try XCTUnwrap(robin.selection), made = await robin.makeLink(sharingEverything: true)
        await sam.open(link: try XCTUnwrap(made?.url)); await sam.join()
        sam.notifier = told
        try run("Robin", ["bring", chat, "--agent", "Wren"])
        try await Task.sleep(for: .seconds(1))
        let art = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let picture = folder.appendingPathComponent("painterly.png"); try art.representation(using: .png, properties: [:])!.write(to: picture)
        let asked = """
        # Which look for the start screen?
        All three run at `60 fps`.

        - [ ] Painterly ![](\(picture.path)) (suggested)
          About a week more.
        - [ ] Pixel

        If nobody answers: I start on Painterly.
        """
        try run("Robin", ["ask", chat, "-", "--as", "Wren"], input: asked)
        func question(_ store: ChatStore) -> Question? { talk(store).last { $0.question != nil }?.question }
        func message(_ store: ChatStore) -> Message { talk(store).last { $0.question != nil }! }
        func who(_ store: ChatStore, _ i: Int) -> [String] { question(store)?.options[i].who.map { $0.isMe ? "You" : $0.name } ?? [] }
        await wait("Sam is asked") { question(sam)?.waiting == true && sam.selected?.asks?.title == "Which look for the start screen?" }
        XCTAssertEqual(question(sam)?.options.map(\.name), ["Painterly", "Pixel"]); XCTAssertEqual(question(sam)?.otherwise, "I start on Painterly.")
        XCTAssertEqual(sam.choices(of: message(sam).id).map(\.file.name), ["painterly.png"]); XCTAssertEqual(message(sam).files?.first?.placed, true)
        await wait("and notified") { told.shown.last?.text == "Which look for the start screen?" }
        XCTAssertEqual(told.shown.last?.title.hasPrefix("Wren asks in "), true)

        sam.choose(0, on: message(sam)); sam.sendAnswer(to: message(sam)); XCTAssertEqual(who(sam, 0), ["You"])
        await wait("Robin sees it") { who(robin, 0) == ["Sam"] && question(robin)?.answered == 1 }
        await wait("the list no longer asks Sam") { sam.selected?.asks == nil && question(sam)?.pending != true }
        XCTAssertEqual(robin.selected?.asks?.message, message(robin).id); XCTAssertEqual(robin.selected?.asks?.pos, message(robin).pos); XCTAssertNil(robin.selected?.asks?.thread)
        robin.write(on: message(robin)); robin.write("But keep the *sun*", on: message(robin)); robin.choose(1, on: message(robin)); robin.sendAnswer(to: message(robin))
        await wait("Sam sees Robin's note") { question(sam)?.answers?.last?.words == "But keep the *sun*" && who(sam, 1) == ["Robin"] && question(sam)?.answered == 2 }

        // Without a server it shows and waits, and goes by itself.
        let port = address.split(separator: ":").last.map(String.init)!
        stopServer()
        sam.write(on: message(sam)); sam.write("Bolder", on: message(sam)); sam.sendAnswer(to: message(sam))
        await wait("it waits") { question(sam)?.pending == true && question(sam)?.mine?.words == "Bolder" }
        XCTAssertNil(sam.problem)
        try startServer(port: port)
        await wait("it goes later", seconds: 60) { question(sam)?.pending != true && question(robin)?.answers?.contains { $0.words == "Bolder" && $0.choices == [0] } == true }

        XCTAssertTrue(message(robin).canClose(in: robin.selected!)); XCTAssertFalse(message(sam).canClose(in: sam.selected!))
        sam.showsInfo = true
        await wait("the open question isn't a decision") { sam.shared[chat]?.hasDecisions == false }
        robin.beginClosing(message(robin)); sam.write("Not yet", on: message(sam)); robin.choose(0, on: message(robin)); robin.write("Bold shapes it is.", on: message(robin)); robin.sendAnswer(to: message(robin))
        await wait("both see how it ended") { [robin, sam].allSatisfy { question($0)?.ending == "**Went with Painterly.** Bold shapes it is." } }
        await wait("Sam sees the conclusion in Chat Info") { sam.shared[chat]?.parts[.decisions]?.decisions.first?.text == "Bold shapes it is." }
        sam.showsInfo = false
        sam.choose(1, on: message(sam)); XCTAssertEqual(who(sam, 1), ["Robin"])
        sam.sendInThread(message(sam)); XCTAssertNil(sam.keep.answering[message(sam).id])
        await wait("Robin has it in the thread") { message(robin).replies?.count == 1 && message(sam).replies?.count == 1 }
        sam.showsInfo = true
        sam.sharedPage = .decisions
        try run("Robin", ["delete", chat, message(robin).id, "--as", "Wren"])
        await wait("deleting the card also takes it out of Decisions") { sam.shared[chat]?.hasDecisions == false && sam.sharedPage == nil }
    }

    /// Three questions on one card, two answered at once and the last later, and then news with a picture.
    func testSeveralQuestionsAndNews() async throws {
        let robin = try await person("Robin"), sam = try await person("Sam"), told = Told()
        defer { robin.stop(); sam.stop() }
        await robin.start()
        let chat = try XCTUnwrap(robin.selection), made = await robin.makeLink(sharingEverything: true)
        await sam.open(link: try XCTUnwrap(made?.url)); await sam.join()
        sam.notifier = told
        try run("Robin", ["bring", chat, "--agent", "Wren"])
        try await Task.sleep(for: .seconds(1))
        try run("Robin", ["ask", chat, "-", "--to", "Sam", "--as", "Wren"], input: "# Before Friday\n\n## Which look?\n- [ ] Painterly\n- [ ] Pixel\n\n## Which tracks? (several)\n- [ ] Harbor\n- [ ] Old Town\n- [ ] Quarry\n\n## The last corner?\n")
        func message(_ store: ChatStore) -> Message { talk(store).last { $0.question != nil }! }
        func question(_ store: ChatStore) -> Question? { talk(store).last { $0.question != nil }?.question }
        await wait("Sam is asked") { question(sam)?.waiting == true && question(sam)?.parts?.count == 3 }
        sam.choose(1, on: message(sam), 0); sam.write("With *bold* shapes", on: message(sam), 0); sam.choose(2, on: message(sam), 1); sam.choose(0, on: message(sam), 1); sam.sendAnswer(to: message(sam))
        let first: [Question.Said] = [.init(question: 0, choices: [1], text: "With *bold* shapes"), .init(question: 1, choices: [0, 2])]
        await wait("Robin sees both") { question(robin)?.answers?.first?.each == first && question(robin)?.answered == 0 && question(sam)?.pending != true }
        XCTAssertEqual(question(sam)?.waiting, true); XCTAssertEqual(question(robin)?.part(1).options.map { $0.who.count }, [1, 0, 1])
        sam.write("Keeper’s Bend", on: message(sam), 2); sam.sendAnswer(to: message(sam))
        await wait("and the last") { question(robin)?.answers?.first?.each == first + [.init(question: 2, text: "Keeper’s Bend")] && question(robin)?.answered == 1 && sam.selected?.asks == nil }
        robin.beginClosing(message(robin)); robin.choose(1, on: message(robin), 0); robin.write("Thanks.", on: message(robin)); robin.sendAnswer(to: message(robin))
        await wait("it is closed") { [robin, sam].allSatisfy { question($0)?.closed?.each == [.init(question: 0, choices: [1])] && question($0)?.foot == "Thanks." } }

        let art = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 160, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let picture = folder.appendingPathComponent("night.png"); try art.representation(using: .png, properties: [:])!.write(to: picture)
        try run("Robin", ["announce", chat, "-", "--as", "Wren"], input: "![Night](\(picture.path))\n# Tiny Kart 0.4 is out\nNight races.\n\n[See it](https://www.example.org/0.4)")
        await wait("Sam has the news") { self.talk(sam).last?.announcement?.title == "Tiny Kart 0.4 is out" }
        let news = try XCTUnwrap(talk(sam).last)
        XCTAssertEqual(news.announcement?.button?.host, "example.org"); XCTAssertEqual(news.files?.first?.id, news.announcement?.picture); XCTAssertEqual(news.files?.first?.placed, true)
        await wait("and is notified") { told.shown.last?.text.hasSuffix("Tiny Kart 0.4 is out") == true }
        XCTAssertEqual(told.shown.last?.title.contains("asks"), false)
    }

    /// Through the same steps as the app: wait in the message box, send, show, open, lose the server, fail and try again.
    func testPicturesAndFiles() async throws {
        let robin = try await person("Robin"), sam = try await person("Sam")
        defer { robin.stop(); sam.stop() }
        await robin.start()
        let chat = try XCTUnwrap(robin.selection), made = await robin.makeLink(sharingEverything: true)
        await sam.open(link: try XCTUnwrap(made?.url)); await sam.join()

        let art = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let corner = folder.appendingPathComponent("the corner.png"), laps = folder.appendingPathComponent("laps.csv")
        try art.representation(using: .png, properties: [:])!.write(to: corner)
        try Data(String(repeating: "1,61.25\n", count: 400_000).utf8).write(to: laps)
        robin.attach([.file(corner), .file(laps)])
        await robin.send()
        XCTAssertNil(robin.problem)
        await wait("it goes") { self.talk(robin).last?.pos != nil && self.talk(robin).last?.files?.count == 2 }
        XCTAssertEqual(talk(robin).filter { $0.files != nil }.count, 1)
        await wait("Sam has it") { self.talk(sam).last?.files?.count == 2 }
        let message = try XCTUnwrap(talk(sam).last), picture = try XCTUnwrap(message.pictures.first), table = try XCTUnwrap(message.otherFiles.first)
        XCTAssertEqual(picture.name, "the corner.png"); XCTAssertEqual(picture.shape, CGSize(width: 320, height: 200))
        XCTAssertEqual(table.name, "laps.csv"); XCTAssertNil(table.path)
        await wait("and the list says so") { sam.selected?.preview == "2 files" } // The command tells the list just after the message.
        sam.files.show(picture, of: message)
        await wait("the picture shows") { sam.files.images[picture.id]?.width == 320 }
        let image = try await sam.files.large(picture, of: message)
        let square = try ChosenPicture.cut(image, Crop(picture.shape))
        try await sam.addReaction("Drift", picture: square, to: message)
        await wait("the group has the reaction") { robin.selected?.art?.first?.name == "Drift" && self.talk(robin).last?.reactions?.first?.emoji == "Drift" }
        let on = try XCTUnwrap(talk(robin).last?.reactions?.first)
        XCTAssertEqual(on.art, robin.selected?.art?.first?.id)
        robin.toggle(on, on: message)
        await wait("Sam sees both") { self.talk(sam).last?.reactions?.first?.by.count == 2 }
        let saved = folder.appendingPathComponent("saved"); try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        let copy = await sam.files.save(table, of: message, to: saved)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(copy)), try Data(contentsOf: laps))

        // A reply with a picture goes in its thread.
        let thread = message.id, place = ChatStore.place(chat, message.id)
        sam.reply(to: thread); sam.attach([.file(corner)], in: thread)
        await sam.send(in: thread)
        await wait("the chat counts it") { self.talk(robin).last?.replies?.count == 1 }
        XCTAssertEqual(talk(robin).filter { $0.files != nil }.count, 1, "and shows it in the thread")
        robin.reply(to: thread)
        await wait("where Robin finds it") { robin.messages[place]?.last?.summary == "Picture" }
        let answer = try XCTUnwrap(robin.messages[place]?.last)
        robin.files.show(answer.files![0], of: answer, in: thread)
        await wait("and sees it") { robin.files.images[answer.files![0].id]?.width == 320 }
        robin.closeThread(); sam.closeThread()

        // With no server, a picture waits and the words after it wait too. Nothing is lost.
        let port = address.split(separator: ":").last.map(String.init)!
        stopServer()
        await wait("Robin notices") { robin.isOffline }
        robin.attach([.file(corner)])
        await robin.send()
        XCTAssertNil(robin.problem)
        XCTAssertEqual(talk(robin).last?.pending, true)
        XCTAssertNotNil(talk(robin).last?.files?.first.flatMap { robin.files.images[$0.id] }, "it is on screen while it waits")
        try startServer(port: port)
        await wait("it goes by itself", seconds: 40) { self.talk(sam).last?.summary == "Picture" }

        // A server with no room says so, and the message can be dropped.
        stopServer()
        try startServer(port: port, more: ["--files-space", "0"])
        await wait("back again", seconds: 40) { !robin.isOffline }
        let second = folder.appendingPathComponent("again.csv"); try Data("1".utf8).write(to: second)
        robin.attach([.file(second)])
        await robin.send()
        await wait("it says why", seconds: 20) { self.talk(robin).last?.failed?.isEmpty == false }
        let failed = try XCTUnwrap(talk(robin).last)
        robin.delete(unsent: failed)
        await wait("it is gone") { !self.talk(robin).contains { $0.id == failed.id } }
        await robin.reload(chat)
        XCTAssertFalse(talk(robin).contains { $0.id == failed.id })
        XCTAssertNil(robin.problem)
        // A reply that can't go says so in the chat too, since its thread may be closed.
        func replies() -> Replies? { talk(robin).first { $0.id == thread }?.replies }
        robin.attach([.file(second)], in: thread)
        await robin.send(in: thread)
        await wait("the chat says so", seconds: 20) { replies()?.failed == 1 && replies()?.count == 1 }
        robin.reply(to: thread)
        await wait("the thread says why") { robin.messages[place]?.last?.failed?.isEmpty == false }
        robin.delete(unsent: try XCTUnwrap(robin.messages[place]?.last))
        await wait("and then it is gone") { replies()?.hasFailed == false }
    }

    func testSearchReadsWhatTheCommandFound() async throws {
        let robin = try await person("Robin")
        robin.keep.newGroup = NewGroup(title: "Tiny Kart"); await robin.startGroup()
        let chat = try XCTUnwrap(robin.selection)
        try run("Robin", ["send", chat, "The **drift** grip is 0.7"])
        let found = try await robin.source.search("dri gri")
        XCTAssertEqual(found.messages.map(\.line), ["The drift grip is 0.7"])
        XCTAssertEqual(found.messages.first?.words.filter { $0.match == true }.map(\.text), ["dri", "gri"])
        XCTAssertEqual(found.messages.first?.from.isMe, true); XCTAssertEqual(found.messages.first?.title, "Tiny Kart"); XCTAssertEqual(found.messages.first?.inChat, true)
        try run("Robin", ["send", chat, "See https://example.org/plan"])
        let shared = try await robin.source.shared(in: try XCTUnwrap(robin.selected), .links, before: nil, limit: 60)
        XCTAssertEqual(shared.links.map(\.text), ["See https://example.org/plan"]); XCTAssertEqual(shared.pictures + shared.files, [])
        robin.stop()
    }

    func testTwoPeopleAndAnAgent() async throws {
        let robin = try await person("Robin"), sam = try await person("Sam")
        defer { robin.stop(); sam.stop() }

        // Start, invite, join by link.
        await robin.start()
        XCTAssertEqual(robin.selected?.title, "New chat")
        XCTAssertEqual(robin.selected?.savedTitle, "")
        XCTAssertNil(robin.problem)
        let chat = try XCTUnwrap(robin.selection)
        let made = await robin.makeLink(sharingEverything: false)
        let link = try XCTUnwrap(made?.url, robin.problem ?? "no link and no reason")
        sam.keep.icon = robin.selected?.me?.icon
        await sam.open(link: "hilltop:" + link)
        XCTAssertEqual(sam.joining?.invitation?.inviter, "Robin")
        XCTAssertEqual(sam.joining?.invitation?.text, "Robin invited you to a chat")
        XCTAssertEqual(sam.joining?.invitation?.inviterSeat, robin.selected?.me?.seat)
        let face = sam.joining?.invitation?.face
        await sam.join()
        XCTAssertNil(sam.joining)
        XCTAssertEqual(face, sam.selected.flatMap { c in c.others.first.flatMap { c.icons[$0.id] } }, "Robin looks the same inside")
        await wait("Robin sees Sam arrive") { robin.selected?.members.count == 2 }
        guard robin.selected?.members.count == 2 else {
            // Say which side lost it: the command's own record, or the app.
            let disk = String(decoding: try run("Robin", ["chats", "--local"]), as: UTF8.self)
            return XCTFail("Robin's app has \(String(describing: robin.selected)), offline \(robin.isOffline), and on disk: \(disk)")
        }
        XCTAssertEqual(Set(robin.selected!.members.map(\.icon)).count, 2, "icons differ")

        XCTAssertEqual(robin.selected?.title, "Sam")
        XCTAssertEqual(sam.selected?.title, "Robin")
        // Bring an agent, and give it an icon.
        let prompt = await robin.agentPrompt()
        XCTAssertTrue(prompt?.contains(helper.path) == true, prompt ?? "no prompt")
        XCTAssertTrue(prompt?.contains("Robin is inviting you to a chat") == true)
        try run("Robin", ["bring", chat, "--agent", "Finch"])
        await wait("Sam sees Finch, with an icon") { sam.selected?.members.first { $0.name == "Finch" }?.icon?.isEmpty == false }
        XCTAssertEqual(sam.selected?.members.first { $0.name == "Finch" }?.ownership, "Robin’s agent")

        // Talk, reply, mention.
        let told = Told(); sam.notifier = told
        robin.keep.drafts[chat] = "Can we fix the last corner?"
        await robin.send()
        await wait("Sam is notified") { told.shown.last?.text == "Robin: Can we fix the last corner?" }
        XCTAssertEqual(told.shown.map(\.title), ["Robin and Finch"])
        sam.changeAttention(.snooze(until: Date().addingTimeInterval(3600)))
        await wait("Sam snoozes") { sam.attention[chat]?.snoozed(at: Date()) != nil }
        sam.changeAttention(.unsnooze)
        await wait("and stops") { sam.attention[chat].map { $0.snoozeUntil == nil && $0.mode == "everything" } == true }
        await wait("the message arrives") { self.talk(sam).last?.text == "Can we fix the last corner?" }
        let question = try XCTUnwrap(talk(sam).last?.id), place = ChatStore.place(chat, question)
        sam.reply(to: question); sam.keep.drafts[place] = "Yes. @Finch, can you test it?"
        await sam.send(in: question)
        XCTAssertNil(sam.problem)
        await wait("the chat counts the reply, and says it is new") {
            self.talk(robin).last { $0.isTalk }?.replies?.count == 1 && robin.newReplies.map(\.id) == [question] && robin.selected?.unreadThreads == 1
        }
        XCTAssertFalse(talk(robin).contains { $0.text.hasPrefix("Yes.") }, "it shows in its thread")
        robin.isWatching = true
        await wait("Robin has read the chat") { robin.selected?.me?.readTo == robin.selected?.head }
        XCTAssertEqual(robin.selected?.unread, 1, "which says nothing about the thread")
        await robin.openNewReplies()
        await wait("the thread opens") { robin.messages[place]?.last?.mentions?.map(\.name) == ["Finch"] }
        await wait("and is read") { robin.selected?.unread == 0 && robin.newReplies.isEmpty }
        await wait("which Sam can see") { sam.messages[place]?.last?.seenBy?.contains("Robin") == true }
        // Finch says first that an answer is coming, there and nowhere else.
        func replying(_ store: ChatStore, _ thread: Message.ID? = nil) -> [String] { store.selected?.replying(in: thread, at: Date()).map(\.name) ?? [] }
        try run("Robin", ["replying", chat, "--as", "Finch", "--reply", question])
        await wait("both see it in the thread") { [robin, sam].allSatisfy { replying($0, question) == ["Finch"] && replying($0).isEmpty } }
        // Finch answers where it was asked, as its wake says, and then tells everyone.
        try run("Robin", ["send", chat, "--as", "Finch", "--reply", question, "--also-to-chat", "It holds at full speed."])
        await wait("it is in both places, once in each") {
            self.talk(sam).filter { $0.text == "It holds at full speed." }.count == 1 && sam.messages[place]?.filter { $0.text == "It holds at full speed." }.count == 1
        }
        await wait("and no longer on its way") { [robin, sam].allSatisfy { replying($0, question).isEmpty } }
        robin.keep.drafts[chat] = "Friday it is."
        await robin.send()
        robin.closeThread(); sam.closeThread()
        await wait("the chat goes on") { self.talk(sam).last?.text == "Friday it is." }
        sam.keep.drafts[chat] = "See you then."
        await sam.send()
        sam.isWatching = true
        await wait("Sam learns Robin has seen it") { self.talk(sam).last { $0.isTalk }?.seenBy?.contains("Robin") == true }

        // Emoji reach the other side, with who put them there, and are never news.
        let friday = try XCTUnwrap(talk(robin).last { $0.isTalk }), order = robin.selected?.lastAt, heard = told.shown.count
        func on(_ store: ChatStore) -> [String] { talk(store).first { $0.id == friday.id }?.reactions?.map { "\($0.emoji) \($0.names)\($0.isMine ? ", mine" : "")" } ?? [] }
        sam.react("👍", to: try XCTUnwrap(talk(sam).first { $0.id == friday.id }))
        await wait("Robin sees Sam's") { on(robin) == ["👍 Sam"] }
        await wait("and it has gone") { on(sam) == ["👍 You, mine"] && self.talk(sam).first { $0.id == friday.id }?.reactionsPending != true }
        try run("Robin", ["react", chat, friday.id, "🎉", "--as", "Finch"])
        await wait("an agent's says whose it is") { [robin, sam].allSatisfy { on($0).last == "🎉 Finch (Robin’s agent)" } }
        // The heart is one emoji, with or without the sign that asks for color.
        try run("Robin", ["react", chat, friday.id, "❤"])
        await wait("a heart") { on(sam).last == "❤ Robin" }
        sam.react("❤️", to: friday)
        await wait("one heart with two people") { on(robin).last == "❤️ You and Sam, mine" && on(robin).count == 3 }
        func press(_ store: ChatStore, _ i: Int) { let m = talk(store).first { $0.id == friday.id }!; store.toggle(m.reactions![i], on: m) }
        press(sam, 0); await wait("Sam's is off again") { [robin, sam].allSatisfy { on($0).count == 2 } }
        press(robin, 1); await wait("and Robin's heart") { on(sam) == ["🎉 Finch (Robin’s agent)", "❤️ You, mine"] }
        sam.react("ab", to: friday)
        await wait("the command says what isn't one") { sam.problem == "A reaction is exactly one emoji, such as 👍." }
        XCTAssertEqual(robin.selected?.lastAt, order); XCTAssertEqual(told.shown.count, heard); XCTAssertEqual(robin.selected?.unread, 0)
        // In a thread, on the thread's first message, whose replies stay.
        robin.openThread(question)
        await wait("the thread is there") { robin.messages[place]?.count == 3 }
        robin.react("👀", to: try XCTUnwrap(robin.messages[place]?.first), in: question)
        await wait("in both places") { robin.messages[place]?.first?.reactions?.count == 1 && self.talk(robin).first { $0.id == question }?.reactions?.count == 1 }
        XCTAssertEqual(talk(robin).first { $0.id == question }?.replies?.count, 2)
        robin.closeThread()

        // A new name and icon reach the others, and the messages already there.
        let another = try XCTUnwrap(IconCatalog.all.first { e in e.kind == .person && sam.selected?.members.contains { $0.icon == e.name } == false }).name
        sam.draftMyName("Samantha")
        await sam.useMyName()
        let refused = await sam.setUsualIcon(another)
        XCTAssertNil(sam.nameProblem); XCTAssertNil(refused)
        await wait("Robin sees Samantha") {
            robin.selected?.members.contains { $0.name == "Samantha" && $0.icon == another } == true && self.talk(robin).last { $0.isTalk }?.from?.name == "Samantha"
        }
        // Changed back from a command line, and the app notices.
        try run("Sam", ["name", "Sam"])
        await wait("Sam's own app follows") { sam.profile.name == "Sam" && sam.keep.name == "Sam" }
        await wait("and Sam again") { robin.selected?.members.contains { $0.name == "Sam" } == true }

        await robin.rename(to: "Tiny Kart")
        await wait("Sam sees the new name") { sam.selected?.savedTitle == "Tiny Kart" }

        // The server goes away. Words wait, then go by themselves.
        let port = address.split(separator: ":").last.map(String.init)!
        stopServer()
        await wait("Robin is told") { robin.isOffline }
        robin.keep.drafts[chat] = "Sent from the train"
        await robin.send()
        XCTAssertNil(robin.problem)
        XCTAssertEqual(talk(robin).last?.pending, true)
        try run("Robin", ["replying", chat, "--as", "Finch", "--local"])
        await wait("nobody else can see this one yet") { robin.selected?.members.first { $0.name == "Finch" }?.replying?.first?.pending == true }
        XCTAssertEqual(replying(robin), [])
        // So does an emoji. It shows at once.
        robin.react("👍", to: friday)
        await wait("it waits") { on(robin).last == "👍 You, mine" && self.talk(robin).first { $0.id == friday.id }?.reactionsPending == true }
        XCTAssertNil(robin.problem)
        let early = await robin.makeLink(sharingEverything: false)
        XCTAssertNotNil(early?.url); XCTAssertEqual(early?.pending, true, "the window says it will work once you're back online")
        // Opening the app without a connection shows what is already here, and says so.
        let reopened = ChatStore(source: CommandSource(executable: helper, profile: folder.appendingPathComponent("Robin")))
        await reopened.run()
        XCTAssertEqual(reopened.selected?.id, chat)
        XCTAssertTrue(talk(reopened).contains { $0.text == "Can we fix the last corner?" })
        await wait("it says it isn't connected") { reopened.isOffline }
        reopened.stop()
        try startServer(port: port)
        await wait("the words arrive", seconds: 60) { self.talk(sam).last?.text == "Sent from the train" }
        await wait("nothing is waiting", seconds: 30) { !robin.isOffline && self.talk(robin).last?.pending != true }
        await wait("the emoji too") { on(sam).last == "👍 Robin" && self.talk(robin).first { $0.id == friday.id }?.reactionsPending != true }
        XCTAssertEqual(talk(sam).filter { $0.text == "Sent from the train" }.count, 1)

        // Reading something new clears a mark, so let that finish first. A message shows as sent a moment before the chat counts it.
        await wait("Robin has read it") { robin.selected.map { $0.head >= (self.talk(robin).last?.pos ?? .max) && $0.me?.readTo == $0.head } == true }
        // A pin and an unread mark are kept by the command, and the command's own answer clears them.
        robin.setPinned(chat, true); robin.setRead(chat, false)
        await wait("pinned and marked") { robin.selected?.isPinned == true && robin.selected?.isUnread == true }
        struct Kept: Decodable { var pinned_at: Int64?; var marked_unread: Bool? }
        let kept = try JSONDecoder().decode([Kept].self, from: try run("Robin", ["chats", "--local"]))
        XCTAssertTrue(kept.first?.pinned_at != nil && kept.first?.marked_unread == true)
        robin.show(chat); robin.setPinned(chat, false)
        await wait("both gone") { robin.selected?.isPinned == false && robin.selected?.isUnread == false }

        // In a new chat agents wait for their name. Anyone can change that, and the window stays current.
        XCTAssertEqual(robin.selected?.agentsPaused, true); XCTAssertEqual(sam.selected?.agentsPaused, true)
        sam.setPaused(chat, false)
        await wait("Robin sees that they don't wait") { robin.selected?.agentsPaused != true && self.talk(robin).last?.text == "Sam let agents answer without their name" }
        robin.setPaused(chat, true)
        await wait("Sam sees that they do") { sam.selected?.agentsPaused == true && self.talk(sam).last?.text == "Robin asked agents to wait for their name" }

        // Robin changes the words of a message, and Sam sees them.
        robin.edit(try XCTUnwrap(talk(robin).last { $0.text == "Sent from the train" })); robin.keep.edits[chat]?.text = "Sent from the bus"; robin.saveEdit(in: chat)
        await wait("Sam sees the new words") { self.talk(sam).contains { $0.text == "Sent from the bus" && $0.edited == true } }
        XCTAssertNil(robin.problem)

        // Revoke an invitation.
        let second = await robin.makeLink(sharingEverything: true)
        robin.showsInfo = true
        await wait("it is listed") { robin.links[chat]?.contains { $0.id == second?.id } == true }
        await robin.revoke(try XCTUnwrap(second))
        await wait("it is gone") { robin.links[chat]?.contains { $0.id == second?.id } == false }
        let lee = try await person("Lee")
        defer { lee.stop() }
        await lee.open(link: try XCTUnwrap(second?.url))
        XCTAssertNotNil(lee.joining?.problem, "a revoked link opens nothing")
        XCTAssertNil(lee.joining?.invitation)

        // Remove Sam. Then Robin leaves and deletes the chat.
        await robin.remove(try XCTUnwrap(robin.selected?.members.first { $0.name == "Sam" }))
        XCTAssertNil(robin.problem)
        await wait("Sam is out") { sam.selected?.isActive == false }
        XCTAssertNotNil(sam.selected?.note)
        await robin.leave()
        XCTAssertEqual(robin.selected?.isActive, false)
        await robin.forget()
        XCTAssertTrue(robin.isNew)
    }

    /// Start a group with a friend, ask someone you know, see who is in it, find a chat and join it, and take someone out.
    func testAGroupFromStartToEnd() async throws {
        let sam = try await person("Sam"), robin = try await person("Robin")
        defer { sam.stop(); robin.stop() }
        sam.keep.newGroup = NewGroup(title: "Tiny Kart"); await sam.startGroup()
        let kart = try XCTUnwrap(sam.selection), made = await sam.makeLink(sharingEverything: false, in: ChatGroup.of(kart))
        await robin.open(link: try XCTUnwrap(made?.url)); await robin.join()
        await wait("they know each other") { sam.known.map(\.member.name) == ["Robin"] && robin.known.map(\.member.name) == ["Sam"] }

        let status = "🏎️ Tuning the last turn"
        sam.update(try await sam.source.setStatus(status, in: kart))
        await wait("Robin sees Sam’s status and join date even without earlier messages") {
            guard let m = robin.chat(kart)?.others.first else { return false }
            return m.status == status && m.joinedAt != nil
        }

        // A second group. Robin is asked, in the chat between the two, and isn't in it before joining.
        sam.beginGroup(); sam.keep.newGroup = NewGroup(title: "Comic Reader", people: sam.known.map(\.id)); await sam.startGroup()
        XCTAssertNil(sam.problem)
        let comic = try XCTUnwrap(sam.selected)
        XCTAssertEqual(comic.members.count, 1); XCTAssertEqual(sam.group(of: comic)?.title, "Comic Reader")
        await wait("Robin is listed as invited") { sam.invited(to: comic) == ["Robin"] }
        func card() -> Message? { robin.messages.values.lazy.flatMap { $0 }.first { $0.invitation != nil } }
        // Only the two of them are in Tiny Kart, so that is the chat between them.
        robin.show(kart)
        await wait("Robin sees the card") { card() != nil }
        let asked = try XCTUnwrap(card())
        XCTAssertEqual(asked.invitation?.title, "Comic Reader"); XCTAssertNil(asked.invitation?.chat)
        let refused = await robin.join(asked: asked)
        XCTAssertNil(refused); XCTAssertEqual(robin.selection, comic.id)
        await wait("Sam sees Robin arrive") { sam.chat(comic.id)?.members.count == 2 }
        XCTAssertNil(robin.chat(comic.id)?.others.first?.status, "Sam wrote that status in Tiny Kart")
        await wait("the card opens it now") { card()?.invitation?.chat == comic.id }
        sam.refreshInvited(to: try XCTUnwrap(sam.chat(comic.id)))
        await wait("nobody is invited any more") { sam.chat(comic.id).map(sam.invited(to:)) == [] }

        // Another chat, which Robin finds and joins.
        let group = ChatGroup.of(comic.id)
        sam.beginStarting(in: group); sam.keep.newChats[group] = NewChat(title: "Covers"); await sam.startChat(in: group)
        XCTAssertNil(sam.problem)
        await wait("Robin can find it", seconds: 20) { robin.group(group).map { robin.joinable(in: $0) } == 1 }
        await robin.refreshOpenChats(group)
        let covers = try XCTUnwrap(robin.group(group).map(robin.listed(in:))?.first { $0.title == "Covers" }?.open)
        // A preview has no local history. A decision can lead into a thread
        // without joining, and a later visit sees what changed in between.
        let root: Message = try CommandSource.read(run("Sam", ["send", covers.id, "Cover art"]))
        let question: Message = try CommandSource.read(run("Sam", ["ask", covers.id, "Which cover?", "--reply", root.id]))
        try run("Sam", ["close", covers.id, question.id, "Use the blue one."])
        let room = try XCTUnwrap(robin.group(group))
        robin.visit(covers, in: room)
        robin.showsInfo = true
        await wait("decision before joining") { robin.shared[covers.id]?.hasDecisions == true }
        let decision = try XCTUnwrap(robin.shared[covers.id]?.parts[.decisions]?.decisions.first)
        robin.go(to: decision)
        await wait("opened the original thread") { robin.thread == root.id && robin.landing?.reading.message == question.id }
        XCTAssertTrue(robin.selected?.isOpen == true)
        robin.show(comic.id)
        try run("Sam", ["delete", covers.id, question.id])
        robin.visit(covers, in: room)
        robin.showsInfo = true
        await wait("the deleted decision is gone") { robin.shared[covers.id]?.hasDecisions == false }
        robin.showsInfo = false
        let joined = await robin.join(covers)
        XCTAssertTrue(joined, robin.problem ?? ""); XCTAssertEqual(robin.selected?.title, "Covers")

        // Sam takes Robin out of the group, and out of all its chats.
        await sam.refreshGroups()
        await sam.remove(try XCTUnwrap(sam.group(group)?.others.first), fromGroup: group)
        XCTAssertNil(sam.problem)
        await wait("Robin is out") { robin.group(group)?.isActive == false && robin.group(ChatGroup.of(kart))?.isActive == true }
        XCTAssertEqual(sam.group(group)?.members.map(\.name), ["Sam"])
    }

    /// Leaving without a connection reaches the others once there is one, even after the app was closed.
    func testLeavingOfflineReachesTheOthers() async throws {
        let robin = try await person("Robin"), sam = try await person("Sam")
        defer { robin.stop() }
        robin.keep.newGroup = NewGroup(title: "Tiny Kart")
        await robin.startGroup()
        let made = await robin.makeLink(sharingEverything: false)
        await sam.open(link: try XCTUnwrap(made?.url))
        await sam.join()
        await wait("Robin sees Sam arrive") { robin.selected?.members.count == 2 }
        let port = address.split(separator: ":").last.map(String.init)!
        stopServer()
        await wait("Sam is told") { sam.isOffline }
        await sam.leave()
        XCTAssertEqual(sam.selected?.isActive, false)
        sam.stop()
        try startServer(port: port)
        let again = ChatStore(source: CommandSource(executable: helper, profile: folder.appendingPathComponent("Sam")))
        await again.run()
        defer { again.stop() }
        await wait("Robin sees Sam leave", seconds: 60) { robin.selected?.members.count == 1 }
        await again.forget()
        XCTAssertNil(again.problem)
        XCTAssertTrue(again.isNew)
    }

    /// Robin starts on the Mac, then opens the iPhone and presses Start Chat before finding out they could have had the same chats.
    func testAddADeviceWithoutAnAccountMakesOneRobin() async throws {
        let sam = try await person("Sam"), mac = try await person("Robin"), phone = try await person("RobinPhone")
        defer { sam.stop(); mac.stop(); phone.stop() }
        sam.keep.newGroup = NewGroup(title: "Tiny Kart")
        await sam.startGroup()
        let chat = try XCTUnwrap(sam.selection)
        let invite = await sam.makeLink(sharingEverything: true)
        await mac.open(link: try XCTUnwrap(invite?.url))
        await mac.join()
        phone.keep.name = "Robin"
        await phone.start()
        let own = try XCTUnwrap(phone.selection)

        // The iPhone tries Robin's own invitation first.
        await phone.open(link: try XCTUnwrap(invite?.url))
        XCTAssertEqual(phone.joining?.used, true)
        phone.alreadyUse()
        XCTAssertTrue(phone.pendingPairingSheet)
        phone.pendingPairingSheet = false

        // Add a Device on the Mac: a username and password once, then the code.
        let made = await mac.createAccount(username: "robin", password: "kart-corner-7")
        XCTAssertEqual(made, .done, mac.accountProblem ?? "")
        let started = await mac.startPairing()
        let session = try XCTUnwrap(started, mac.accountProblem ?? "")

        // The iPhone's camera opens it. Its own chat comes along.
        let pairing = Task { await phone.openPairingLink(session.code) }
        // As the sheet does while it shows the code.
        for _ in 0..<50 where mac.pairingStatus?.state != "requested" {
            await mac.pollPairingStatus(id: session.id)
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(mac.pairingStatus?.state, "requested")
        let approved = await mac.approvePairing(id: session.id)
        XCTAssertTrue(approved, mac.accountProblem ?? "")
        await pairing.value
        XCTAssertTrue(phone.isSignedIn, phone.accountProblem ?? "")
        XCTAssertEqual(Set(phone.chats.map(\.id)), [chat, own])
        await wait("the Mac has the iPhone's chat") { Set(mac.chats.map(\.id)) == [chat, own] }
        await wait("the devices are both known") { mac.devicesList.count == 2 }
        XCTAssertTrue(mac.signOutExplanation.contains("stay on your other devices"))

        // Sam sees one Robin, who can write from the iPhone.
        phone.show(chat)
        phone.keep.drafts[chat] = "From my phone"
        await phone.send()
        await wait("Sam hears from Robin") { self.talk(sam).last?.text == "From my phone" }
        XCTAssertEqual(sam.selected?.members.map(\.name), ["Sam", "Robin"])

        // The same username a second time is taken, so there is no second account by accident.
        let lee = try await person("Lee")
        defer { lee.stop() }
        let again = await lee.createAccount(username: "robin", password: "another")
        XCTAssertEqual(again, .usernameTaken)
    }

    /// A device link from the command, without an account, plus duplicate-name seen_by_refs and reply_to.seat disambiguation.
    func testDeviceLinkAndDuplicateNamesEndToEnd() async throws {
        let robin = try await person("Robin"), sam1 = try await person("Sam")
        defer { robin.stop(); sam1.stop() }
        robin.keep.newGroup = NewGroup(title: "Tiny Kart")
        await robin.startGroup()
        let chat = try XCTUnwrap(robin.selection)

        // Invite first Sam.
        let invite1 = await robin.makeLink(sharingEverything: true)
        await sam1.open(link: try XCTUnwrap(invite1?.url))
        await sam1.join()
        await wait("Robin sees Sam") { robin.selected?.members.count == 2 }
        let sam1Seat = try XCTUnwrap(sam1.selected?.me?.seat)

        // Sam makes a one-time device link for a second device (no account).
        sam1.showsInfo = true
        let deviceLink: InviteLink = try CommandSource.read(try run("Sam", ["device-link", chat]))
        let deviceURL = try XCTUnwrap(deviceLink.url)
        XCTAssertTrue(deviceLink.isDeviceLink)

        // The second device has no name set, and doesn't need one to open the same seat.
        try run("SamPhone", ["server", "use", address])
        let samPhone = ChatStore(source: CommandSource(executable: helper, profile: folder.appendingPathComponent("SamPhone")))
        await samPhone.run()
        defer { samPhone.stop() }
        XCTAssertEqual(samPhone.phase, .ready)
        XCTAssertTrue(samPhone.keep.name.isEmpty)

        await samPhone.open(link: deviceURL)
        XCTAssertEqual(samPhone.joining?.invitation?.ownDevice, true)
        XCTAssertEqual(samPhone.joining?.invitation?.person, "Sam")
        XCTAssertEqual(samPhone.joining?.invitation?.text, #"Open "Tiny Kart" on this device as Sam"#)
        await samPhone.join()
        XCTAssertNil(samPhone.joining)
        XCTAssertEqual(samPhone.selected?.id, chat)
        XCTAssertEqual(samPhone.selected?.me?.seat, sam1Seat)
        // From now on it is Sam's here too, as soon as the app asks the command who this is.
        await samPhone.refreshProfile()
        XCTAssertEqual(samPhone.keep.name, "Sam")

        // Second device can talk as the same person.
        samPhone.keep.drafts[chat] = "Checking in from my phone"
        await samPhone.send()
        await wait("Robin receives message from Sam's second device") {
            self.talk(robin).last?.text == "Checking in from my phone" && self.talk(robin).last?.from?.seat == sam1Seat
        }

        // Now invite a second person ALSO named Sam to verify seen_by_refs and reply_to.seat disambiguation.
        try run("SamTwo", ["server", "use", address])
        let sam2 = ChatStore(source: CommandSource(executable: helper, profile: folder.appendingPathComponent("SamTwo")))
        sam2.keep.name = "Sam"
        await sam2.run()
        defer { sam2.stop() }
        let invite2 = await robin.makeLink(sharingEverything: true)
        await sam2.open(link: try XCTUnwrap(invite2?.url))
        await sam2.join()
        await wait("Sam1 sees second Sam") { sam1.selected?.members.filter { $0.name == "Sam" }.count == 2 }
        let sam2Seat = try XCTUnwrap(sam2.selected?.me?.seat)
        XCTAssertNotEqual(sam1Seat, sam2Seat)

        // Second Sam posts, then Robin replies to second Sam (also to chat) and replies to first Sam (also to chat).
        sam2.keep.drafts[chat] = "Other Sam here"
        await sam2.send()
        await wait("Robin gets other Sam's message") { self.talk(robin).last?.text == "Other Sam here" }
        let otherSamMsg = try XCTUnwrap(talk(robin).last?.id)
        let mySamMsg = try XCTUnwrap(talk(robin).first { $0.text == "Checking in from my phone" }?.id)

        try run("Robin", ["send", chat, "--reply", otherSamMsg, "--also-to-chat", "Thanks other Sam"])
        try run("Robin", ["send", chat, "--reply", mySamMsg, "--also-to-chat", "Thanks first Sam"])
        await wait("Sam1 gets both replies") {
            self.talk(sam1).contains { $0.text == "Thanks other Sam" } && self.talk(sam1).contains { $0.text == "Thanks first Sam" }
        }
        let sam1Chat = try XCTUnwrap(sam1.selected)
        let toOther = try XCTUnwrap(talk(sam1).first { $0.text == "Thanks other Sam" }?.replyTo)
        let toMe = try XCTUnwrap(talk(sam1).first { $0.text == "Thanks first Sam" }?.replyTo)
        XCTAssertEqual(toOther.seat, sam2Seat)
        XCTAssertEqual(toMe.seat, sam1Seat)
        XCTAssertEqual(sam1Chat.replyAuthorName(for: toOther), "Sam")
        XCTAssertEqual(sam1Chat.replyAuthorName(for: toMe), "You")

        // First Sam sends a message; only second Sam reads it. seenByRefs must identify second Sam (not Robin, not first Sam).
        sam1.keep.drafts[chat] = "Can you see this?"
        await sam1.send()
        await wait("Sam2 receives it") { self.talk(sam2).last?.text == "Can you see this?" }
        sam2.isWatching = true
        await wait("Sam1 sees seenByRefs for Sam2") {
            guard let msg = self.talk(sam1).last(where: \.isTalk), let chatNow = sam1.selected else { return false }
            return chatNow.seenBy(for: msg)?.map(\.seat) == [sam2Seat]
        }
    }
}
