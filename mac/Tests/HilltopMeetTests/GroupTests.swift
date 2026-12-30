import Foundation
@testable import HilltopMeet
import Testing

@MainActor @Suite struct GroupTests {
    private func loaded(_ source: SampleSource) async -> ChatStore {
        let store = ChatStore(source: source); store.now = { Sample.now }
        await store.load()
        return store
    }
    private func names(_ store: ChatStore) -> [String] {
        store.lines.map { switch $0 { case .group(let g, _): g.title; case .inGroup(let c, _): "  " + c.title; case .chat(let c, let g): c.title + (g.map { " (\($0.title))" } ?? "") } }
    }
    /// The store takes news one at a time, and the made-up source gives it at once.
    private func tell(_ store: ChatStore, _ id: Chat.ID, from source: SampleSource) async { if let chat = await source.list.first(where: { $0.id == id }) { await store.apply(.changed(chat)) } }

    @Test func groupsComeBetweenPinnedChatsAndTheOthers() async throws {
        let source = Sample.groups()
        var store = await loaded(source)
        #expect(names(store) == ["Tiny Kart", "  General", "  Friday build", "  Menu screens", "  Sound", "  Track ideas", "  Robin", "Pocket Synth", "  General", "  Presets", "Sketchpad app", "Mika"])
        // Whatever is said, everything in a group keeps its place.
        let before = names(store)
        try await source.say("Hello?", as: Sample.kartGroup.others[0], in: "menu"); await tell(store, "menu", from: source)
        #expect(names(store) == before)
        _ = try await source.pin("sound", true); _ = try await source.pin(group: "g-synth", true)
        store = await loaded(source)
        #expect(names(store).prefix(4) == ["Sound (Tiny Kart)", "Pocket Synth", "  General", "  Presets"])
        #expect(!names(store).contains("  Sound"))
    }

    @Test func aFoldedGroupShowsWhatIsNewAndWhatIsOpen() async {
        let store = await loaded(Sample.groups())
        store.show("menu"); store.toggle(Sample.kartGroup)
        #expect(names(store).prefix(5) == ["Tiny Kart", "  Menu screens", "  Sound", "  Robin", "Pocket Synth"])
        store.show("presets")
        #expect(!names(store).contains("  Menu screens"))
        // The arrow keys go by what is on screen.
        #expect(store.visibleChats.map(\.id).prefix(2) == ["sound", "robin"])
    }

    @Test func aChatByItselfBecomesAGroupInItsPlace() async {
        let source = Sample.source(), store = await loaded(source)
        #expect(store.groups.isEmpty)
        store.show("kart")
        let said = store.messages["kart"]
        store.keep.drafts["kart"] = "Half a thought"
        store.beginStarting(in: "kart")
        #expect(!store.starting && store.startingIn == "kart")
        store.keep.newChats["kart"] = NewChat(title: "Sound")
        await store.startChat(in: "kart")
        #expect(store.problem == nil && store.startingIn == nil)
        #expect(names(store).prefix(3) == ["Tiny Kart", "  General", "  Sound"])
        #expect(store.selected?.title == "Sound" && store.selected?.listed == true)
        #expect(store.keep.drafts["kart"] == "Half a thought" && store.keep.newChats.isEmpty)
        // Nothing said before is gone, and General says what was started.
        store.show("kart"); await store.reload("kart")
        #expect(store.messages["kart"]?.map(\.id).starts(with: said?.map(\.id) ?? ["?"]) == true)
        #expect(store.messages["kart"]?.last?.opened?.title == "Sound")
    }

    @Test func withoutAGroupNothingIsAskedAboutOne() async {
        let store = await loaded(Sample.source())
        store.beginStarting()
        #expect(store.starting && store.startingIn == nil)
        let alone = await loaded(SampleSource(name: "Sam", chats: [Sample.editor]))
        #expect(!alone.canAddChat(to: alone.chats[0]))
        #expect(names(alone) == [alone.chats[0].title])
    }

    @Test func pickingPeopleMakesItForThem() {
        var new = NewChat()
        #expect(new.isOpen() && !new.isReady())
        new.title = "Sound"
        #expect(new.isOpen() && new.isReady())
        new.people = ["robin/"]
        #expect(!new.isOpen() && new.isReady())
        new.title = ""
        #expect(new.isReady())
        // An open one is found by its name.
        new.chosen = true
        #expect(new.isOpen() && !new.isReady())
    }

    @Test func onePersonAndNoNameIsTheDirectChatThereIs() async {
        let store = await loaded(Sample.groups())
        let robin = store.others(in: "g-kart").first { $0.name == "Robin" }!, lee = store.others(in: "g-kart").first { $0.name == "Lee" }!
        #expect(store.others(in: "g-kart").map(\.name) == ["Robin", "Lee", "Kit", "Wren", "Finch"])
        store.keep.newChats["g-kart"] = NewChat(people: [robin.id]); await store.startChat(in: "g-kart")
        #expect(store.selection == "robin")
        store.keep.newChats["g-kart"] = NewChat(people: [lee.id]); await store.startChat(in: "g-kart")
        #expect(store.selected?.isDirect == true && store.selected?.title == "Lee")
        #expect(names(store).firstIndex(of: "  Lee")! < names(store).firstIndex(of: "  Robin")!)
    }

    @Test func lookingInsideJoinsNothingUntilYouWrite() async throws {
        let source = Sample.groups(), store = await loaded(source)
        store.visit(.init(chat: "trailer", title: "Trailer"), from: "kart")
        await store.reload("trailer")
        #expect(store.selected?.isOpen == true && store.messages["trailer"]?.count == 2)
        #expect(names(store).contains("  Trailer") && !store.chats.contains { $0.id == "trailer" })
        #expect(await source.elsewhere.contains { $0.id == "trailer" })
        // It goes from the list when you go elsewhere.
        store.show("kart")
        #expect(store.looking == nil && !names(store).contains("  Trailer"))
        // Blank words join nothing.
        store.visit(.init(chat: "trailer", title: "Trailer"), from: "kart")
        store.keep.drafts["trailer"] = " \n"; await store.send()
        #expect(store.selected?.isOpen == true)
        store.keep.drafts["trailer"] = "Start on the jump?"; await store.send()
        #expect(store.selected?.isActive == true && store.chats.contains { $0.id == "trailer" } && store.looking == nil)
        #expect(store.messages["trailer"]?.last?.text == "Start on the jump?" && store.keep.drafts["trailer"] == nil)
    }

    @Test func wordsStayWhenJoiningFails() async {
        let source = Sample.groups(), store = await loaded(source)
        store.visit(.init(chat: "trailer", title: "Trailer"), from: "kart"); await store.reload("trailer")
        store.keep.drafts["trailer"] = "Start on the jump?"
        await source.fail(with: ChatProblem(code: "offline", message: "You’re not connected.")); await store.send()
        #expect(store.keep.drafts["trailer"] == "Start on the jump?" && store.problem == "You’re not connected." && store.selected?.isOpen == true)
    }

    @Test func leavingAChatIsNotLeavingTheGroup() async {
        let source = Sample.groups(), store = await loaded(source)
        // An open one can be looked at from outside, so nothing is lost.
        store.show("sound"); await store.leave()
        #expect(store.selected?.id == "sound" && store.selected?.isOpen == true && store.group("g-kart")?.isActive == true)
        #expect(store.messages["sound"]?.isEmpty == false)
        #expect(store.wayBack(to: store.selected!) == nil && store.wayBack(to: store.chat("tracks")!) != nil)
        #expect(store.isGeneral(store.chat("kart")!) && !store.isGeneral(store.chat("tracks")!))
        store.show("tracks"); await store.leave()
        #expect(store.chat("tracks")?.state == "left" && store.group("g-kart")?.isActive == true)
        // The whole group takes its chats with it, and nothing else.
        await store.leave(group: "g-kart")
        #expect(store.group("g-kart")?.isActive == false)
        #expect(store.chats.filter { $0.group == "g-kart" }.allSatisfy { !$0.isActive } && store.chats.filter { $0.group != "g-kart" }.allSatisfy(\.isActive))
        await store.forget(group: "g-kart")
        #expect(names(store) == ["Pocket Synth", "  General", "  Presets", "Sketchpad app", "Mika"])
    }

    @Test func removingSaysFromWhere() async {
        let store = await loaded(Sample.groups())
        var chat = store.chat("tracks")!; chat.members = chat.members.map { var m = $0; m.canRemove = true; return m }
        let lee = chat.members.first { $0.name == "Lee" }!
        #expect(store.removal(of: lee, from: chat) == "Remove Lee from Track ideas")
        #expect(store.removal(of: lee, from: { var room = Sample.kartGroup.room; room.members = chat.members; return room }()) == "Remove Lee from Tiny Kart")
        // Everyone in the group is in General.
        #expect(store.removal(of: lee, from: { var general = chat; general.id = "kart"; return general }()) == nil)
        #expect(store.isWhole(store.chat("kart")!) && !store.isWhole(store.chat("tracks")!))
        #expect(store.missing(from: store.chat("tracks")!).map(\.name) == ["Robin", "Wren", "Finch"])
    }

    @Test func searchFindsSomeoneOnce() async {
        let store = await loaded(Sample.groups())
        store.search = "robin"
        #expect(store.visibleChats.map(\.id) == ["kart", "robin"])
        store.search = "tiny kart"
        #expect(Set(store.visibleChats.compactMap(\.group)) == ["g-kart"] && store.visibleChats.count == 6)
    }

    @Test func everyoneIsOfferedWhereThereAreSeveral() async {
        let store = await loaded(Sample.groups())
        #expect(store.chat("kart")!.mentionable.last?.name == "everyone" && store.chat("kart")!.everyone == "all 4 people")
        #expect(store.chat("robin")!.mentionable.map(\.name) == ["Robin"])
        #expect(!store.chat("presets")!.mentionable.contains { $0.isEveryone })
    }

    @Test func readsWhatTheCommandSays() throws {
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let group = try decoder.decode(ChatGroup.self, from: Data(#"{"id":"g","title":"Tiny Kart","server":"https://chat.example.org","state":"active","me":"sam","agents":[],"members":[{"seat":"s1","name":"Sam","label":"Sam","kind":"person","state":"active","read_to":0,"mine":true,"contact":"abc"}],"general":"c1","chats":[],"unread":0,"changed":4,"offline":false,"pending":0}"#.utf8))
        #expect(group.general == "c1" && group.members[0].isMe && group.members[0].contact == "abc")
        let line = try decoder.decode(Message.self, from: Data(#"{"id":"m","chat":"c1","pos":4,"at":1,"kind":"opened","text":"Sam started Sound","opened":{"chat":"c2","title":"Sound"}}"#.utf8))
        #expect(line.opened == .init(chat: "c2", title: "Sound") && !line.isTalk)
        let gone = try decoder.decode(Message.self, from: Data(#"{"id":"m","chat":"c1","pos":4,"at":1,"kind":"message","text":"","deleted":true}"#.utf8))
        #expect(gone.gist == "Message deleted")
    }

    @Test func aProfileFromBeforeGroupsOpens() throws {
        var keep = Keepsake(); keep.name = "Sam"
        var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(keep)) as? [String: Any])
        for key in ["newChats", "folded", "lastGroup"] { old[key] = nil }
        let read = try JSONDecoder().decode(Keepsake.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(read.name == "Sam" && read.folded.isEmpty && read.newChats.isEmpty)
    }

    @Test func aGroupCanBecomeOneChatAgain() async throws {
        let source = Sample.groups(), store = await loaded(source)
        store.browsingIn = "g-synth"
        await store.apply(.group(ChatGroup(id: "g-synth", title: "", state: "gone", members: [], general: "synth", changed: 90)))
        #expect(store.group("g-synth") == nil && store.browsingIn == nil)
        // Whoever was looking inside another chat of it is left in the one there is.
        store.visit(.init(chat: "trailer", title: "Trailer"), from: "kart")
        await store.apply(.group(ChatGroup(id: "g-kart", title: "", state: "gone", members: [], general: "kart", changed: 90)))
        #expect(store.selection == "kart" && store.looking == nil && store.groups.isEmpty)
    }

    @Test func removedWhileLookingInsideYouAreToldSo() async throws {
        let source = Sample.groups()
        var over = Sample.kartGroup; over.state = "removed"; over.note = "You were removed from this group."; over.changed = 90
        for listed in [false, true] {
            let store = await loaded(source)
            store.visit(.init(chat: "trailer", title: "Trailer"), from: "kart"); store.browsingIn = "g-kart"
            if listed { store.take([over], store.chats) } else { await store.apply(.group(over)) }
            #expect(store.selection == "kart" && store.looking == nil && store.browsingIn == nil)
        }
    }

    @Test func joiningAGroupAgainBringsItBack() async throws {
        let source = Sample.groups(), store = await loaded(source)
        var over = Sample.kartGroup; over.state = "removed"; over.note = "You were removed from this group."; over.changed = 61
        store.update(over)
        #expect(store.ending(of: try #require(store.chat("kart"))) == "You were removed from this group.")
        // What is counted starts again with the new place in it.
        await store.arrive(in: try #require(await source.list.first { $0.id == "kart" }))
        #expect(store.group("g-kart")?.isActive == true && store.selection == "kart")
    }

    @Test func lookingInsideWithoutAConnectionSaysSoAndComesLater() async throws {
        let source = Sample.groups(), store = await loaded(source)
        await source.fail(with: ChatProblem(code: "offline", message: "You’re not connected."))
        store.visit(.init(chat: "trailer", title: "Trailer"), from: "kart"); await store.reload("trailer")
        #expect(store.messages["trailer"] == nil && store.problem == "You’re not connected.")
        await source.fail(with: ChatProblem(code: "no_chat", message: "There is no chat by that name or ID here. Run `chats` to list them.")); await store.reload("trailer")
        #expect(store.problem == "This chat has ended.")
        await source.fail(with: nil)
        await store.apply(.connection(server: "https://chat.example.org", online: true))
        #expect(store.messages["trailer"]?.count == 2 && store.problem == nil)
    }

    // MARK: Answers that take a while

    /// Lets the held answer go once the store waits for it.
    private func whileHeld(_ source: SlowList, _ what: SlowList.Call, _ ask: @escaping @MainActor () async -> Void, _ meanwhile: () async -> Void) async {
        await source.hold(what)
        let asking = Task { await ask() }
        while await !source.isHolding { await Task.yield() }
        await meanwhile(); await source.hold(nil); await asking.value
    }

    @Test func whatYouWriteGoesToTheChatYouWroteItIn() async throws {
        let source = SlowList(Sample.groups()), store = ChatStore(source: source); store.now = { Sample.now }
        await store.load()
        store.keep.drafts["kart"] = "Not finished"
        store.visit(.init(chat: "trailer", title: "Trailer"), from: "kart"); await store.reload("trailer")
        store.keep.drafts["trailer"] = "Start on the jump?"
        await whileHeld(source, .enter, { await store.send() }) { store.show("kart") }
        #expect(store.keep.drafts["kart"] == "Not finished" && store.keep.drafts["trailer"] == nil && store.selection == "kart")
        #expect(try await source.real.messages("trailer", thread: nil, before: nil, limit: 9).last?.text == "Start on the jump?")
        #expect(try await source.real.messages("kart", thread: nil, before: nil, limit: 99).contains { $0.text == "Not finished" } == false)
    }

    @Test func aGroupThatEndsWhileTheListIsOnItsWayStaysGone() async {
        let source = SlowList(Sample.groups()), store = ChatStore(source: source); store.now = { Sample.now }
        await store.load()
        await whileHeld(source, .groups, { await store.refreshGroups() }) {
            await source.real.end(group: "g-synth")
            await store.apply(.group(ChatGroup(id: "g-synth", title: "", state: "gone", members: [], general: "synth", changed: 90)))
        }
        #expect(store.group("g-synth") == nil && store.group("g-kart") != nil)
    }

    @Test func anOpenChatYouLeftElsewhereCanBeLookedInto() async throws {
        let source = Sample.groups(), store = await loaded(source)
        _ = try await source.leave("sound"); await tell(store, "sound", from: source)
        #expect(store.chat("sound")?.state == "left")
        store.visit(OpenChat(id: "sound", title: "Sound"), in: Sample.kartGroup)
        for _ in 0..<200 where store.selected?.isOpen != true { try await Task.sleep(for: .milliseconds(5)) }
        #expect(store.selection == "sound" && store.selected?.isOpen == true && !store.chats.contains { $0.id == "sound" })
        await store.joinOpen()
        #expect(store.selected?.isActive == true)
    }

    @Test func behindASheetNothingIsRead() async throws {
        let source = Sample.groups(), store = await loaded(source)
        store.isWatching = true; store.show("menu"); await store.reload("menu")
        func read() -> Bool { store.chat("menu").map { $0.me?.readTo == $0.head } ?? false }
        func settle() async throws { for _ in 0..<40 where !read() { try await Task.sleep(for: .milliseconds(5)) } }
        try await settle(); #expect(read())
        store.beginStarting(in: "g-kart")
        try await source.say("Are you there?", as: Sample.kartGroup.others[0], in: "menu"); await tell(store, "menu", from: source); try await settle()
        #expect(!read() && !store.isLooking(at: "menu"))
        store.startingIn = nil; try await settle()
        #expect(read())
    }

    @Test func aNotificationWaitsForItsChat() async throws {
        let source = Sample.groups(), store = await loaded(source)
        // Someone added you while Hilltop slept. The app is back before the news is.
        let new = try await source.start("Paint", in: "g-kart", groupTitle: "", with: [], open: false)
        store.open(notified: new.id)
        for _ in 0..<200 where store.selection != new.id { try await Task.sleep(for: .milliseconds(5)) }
        #expect(store.selection == new.id)
        // It can come even later, and by then you may have gone somewhere else.
        func late(_ id: Chat.ID) -> Chat { var chat = new; chat.id = id; return chat }
        store.open(notified: "late"); await store.apply(.changed(late("late")))
        #expect(store.selection == "late")
        store.open(notified: "later"); store.show("menu"); await store.apply(.changed(late("later")))
        #expect(store.selection == "menu")
    }

    @Test func goingSomewhereClosesWhatCoversIt() async throws {
        let source = Sample.groups(), store = await loaded(source)
        await source.offer(Sample.invitation, link: Sample.link)
        store.restsOnList = true
        let covers: [(String, () -> Void)] = [("New Chat", { store.beginStarting(in: "g-kart") }), ("Browse Chats", { store.browse("g-kart") }), ("a group", { store.showInfo(ofGroup: "g-kart") }), ("a new chat", { store.startApart() })]
        func isClear() -> Bool { store.startingIn == nil && store.browsingIn == nil && store.groupPage == nil && !store.starting }
        for (what, cover) in covers {
            cover(); #expect(!isClear(), "\(what)")
            store.open(notified: "menu"); #expect(isClear() && store.joining == nil && store.selection == "menu", "a notification over \(what)")
            store.selection = nil
            cover(); await store.open(link: Sample.link); #expect(isClear() && store.joining?.invitation != nil, "a link over \(what)")
            cover(); #expect(store.joining == nil, "\(what) over a link")
            store.enter(store.chat("sound")!); #expect(isClear() && store.selection == "sound", "an invitation over \(what)")
            store.selection = nil
            cover(); store.showInvitations(); #expect(isClear(), "the list over \(what)")
        }
    }

    @Test func leavingASheetForAnotherChatReadsNothingInTheFirst() async throws {
        let source = Sample.groups(), store = await loaded(source)
        store.isWatching = true
        func news() async throws {
            store.show("menu"); await store.reload("menu"); await store.reload("menu")
            for _ in 0..<100 where store.chat("menu")?.isUnread == true { try await Task.sleep(for: .milliseconds(5)) }
            #expect(store.chat("menu")?.isUnread == false)
        }
        let ways: [(String, () -> Void, () async -> Void)] = [
            ("Start Chat", { store.beginStarting(in: "g-kart") }, { store.keep.newChats["g-kart"] = NewChat(title: "Paint"); await store.startChat(in: "g-kart") }),
            ("Browse Chats", { store.browse("g-kart") }, { store.visit(OpenChat(id: "sound", title: "Sound"), in: Sample.kartGroup) }),
            ("New Chat from Browse Chats", { store.browse("g-kart") }, { store.beginStarting(in: "g-kart") }),
            ("a link", { store.browse("g-kart") }, { await store.open(link: "hello") }),
        ]
        for (what, cover, go) in ways {
            try await news(); cover()
            try await source.say("Are you there?", as: Sample.kartGroup.others[0], in: "menu"); await tell(store, "menu", from: source)
            await go(); try await Task.sleep(for: .milliseconds(60))
            #expect(store.chat("menu")?.isUnread == true, "\(what)")
            #expect(await source.list.first { $0.id == "menu" }?.isUnread == true, "\(what), for everyone")
        }
    }

    @Test func browsingLeavesOutGeneral() async throws {
        let some = await loaded(Sample.groups()), none = await loaded(Sample.groups(onlyGeneral: true))
        for store in [some, none] { await store.refreshOpenChats("g-kart") }
        #expect(Set(some.openChats["g-kart"]?.map(\.id) ?? []) == ["sound", "friday", "menu", "trailer", "music"])
        // Nothing to browse, which isn't the same as not knowing yet.
        #expect(none.openChats["g-kart"] == [])
    }

    @Test func lookingInsideAgainShowsEverythingSince() async throws {
        let source = Sample.groups(), store = await loaded(source)
        store.show("sound"); await store.reload("sound")
        _ = try await source.leave("sound"); await tell(store, "sound", from: source)
        store.show("menu")
        try await source.say("After you left", as: Sample.kartGroup.others[0], in: "sound")
        store.visit(OpenChat(id: "sound", title: "Sound"), in: Sample.kartGroup)
        for _ in 0..<200 where store.messages["sound"] == nil || store.selected?.isOpen != true { try await Task.sleep(for: .milliseconds(5)) }
        #expect(store.messages["sound"]?.last?.text == "After you left")
    }

    @Test func lateNewsOfAChatYouLeftChangesNothing() async throws {
        let source = Sample.groups(), store = await loaded(source)
        store.show("sound"); await store.reload("sound")
        var ended = try #require(store.chat("sound")); ended.state = "left"; ended.changed = (ended.changed ?? 0) + 50
        await store.leave()
        #expect(store.selected?.isOpen == true)
        await store.apply(.changed(ended))
        #expect(store.selected?.isOpen == true && !store.chats.contains { $0.id == "sound" })
    }

    @Test func someoneNewCanSeeEverythingAlsoWhereYouHaveNotBeen() async {
        let store = ChatStore(source: Sample.groups())
        store.restsOnList = true; await store.load()
        #expect(store.messages["kart"] == nil && store.hasTalk(in: "kart"))
        #expect(!ChatStore(source: Sample.groups()).hasTalk(in: "kart"))
    }

    @Test func anEmptyOpenChatSaysWhoCanJoin() async throws {
        let store = await loaded(Sample.groups())
        func chat(_ id: String) throws -> Chat { try #require(store.chat(id)) }
        #expect(store.alone(in: try chat("sound")) == "Anyone in Tiny Kart can join")
        #expect(store.alone(in: try chat("tracks")) == "It’s just you here")
        #expect(try chat("tracks").isUnlisted); #expect(try !chat("robin").isUnlisted); #expect(try !chat("sound").isUnlisted)
    }
}
