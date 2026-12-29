import Foundation
@testable import HilltopMeet
import Testing

private actor Asked: CommandRunner {
    var asked: [[String]] = []
    let answer: String
    init(_ answer: String) { self.answer = answer }
    func run(_ arguments: [String], input: String?) -> Data { asked.append(arguments); return Data(answer.utf8) }
    nonisolated func lines(_ arguments: [String]) -> AsyncStream<Data> { AsyncStream { $0.finish() } }
}

@MainActor @Suite struct OnlyChatTests {
    private func loaded(_ source: SampleSource) async -> ChatStore {
        let store = ChatStore(source: source); store.now = { Sample.now }
        await store.load(); await store.refreshAgents()
        return store
    }
    private func member(_ name: String, in place: String, _ store: ChatStore) throws -> Member { try #require(store.everyone(in: place).first { $0.name == name }) }

    @Test func aLinkIsMadeForTheSwitch() async throws {
        let source = await Sample.guests(), store = await loaded(source)
        #expect(await store.makeLink(sharingEverything: false, in: "kart")?.onlyChat == nil)
        let link = try #require(await store.makeLink(sharingEverything: true, onlyChat: true, in: "kart"))
        #expect(link.onlyChat == true && link.history == "all" && link.detail(now: Sample.now).hasSuffix(" · " + Member.onlyChats))
        await source.configureAccount(username: "sam")
        #expect(await store.invite(username: "juniper", to: "kart", sharingEverything: false, onlyChat: true) == nil)
        #expect(await source.links(in: "kart").last?.onlyChat == true)
    }

    @Test func withoutTheServerThereIsNoLinkAtAll() async throws {
        let source = await Sample.guests(), store = await loaded(source)
        // Mika's chat is on a server that doesn't have it, and nothing there offers it.
        let mika = try #require(store.chat("Mika"))
        #expect(mika.canLimit != true && mika.canBring && store.canAddChat(to: mika) && mika.members.allSatisfy { !store.canLimit($0, in: mika) })
        #expect(await store.makeLink(sharingEverything: false, onlyChat: true, in: "Mika") == nil && store.problem?.contains("has to update it") == true)
        await source.fail(with: ChatProblem(code: "offline", message: "Check your connection and try again."))
        #expect(await store.makeLink(sharingEverything: false, onlyChat: true, in: "kart") == nil && store.problem == "Check your connection and try again.")
        #expect(await source.links(in: "Mika").isEmpty); #expect(await source.links(in: "kart").isEmpty)
    }

    @Test func sayingItOfSomeoneHoldsInTheWholeGroup() async throws {
        let store = await loaded(await Sample.guests()), tracks = try #require(store.chat("tracks"))
        #expect(store.canLimit(try member("Lee", in: "tracks", store), in: tracks) && !store.canLimit(tracks.me!, in: tracks))
        await store.setOnlyChat(try member("Lee", in: "tracks", store), true, in: "tracks")
        for place in ["tracks", "kart", "g-kart"] { #expect(try member("Lee", in: place, store).onlyChat == true, "\(place)") }
        // From the group's page too.
        await store.setOnlyChat(try member("Kit", in: "g-kart", store), false, in: "g-kart")
        #expect(try member("Kit", in: "tracks", store).onlyChat == nil && store.problem == nil)
    }

    @Test func whatIsRefusedSaysWhy() async throws {
        let source = await Sample.guests(), store = await loaded(source), lee = try member("Lee", in: "kart", store)
        await source.fail(with: ChatProblem(code: "forbidden", message: "Only the longest-standing member who can do more than chat can say this."))
        await store.setOnlyChat(lee, true, in: "kart")
        #expect(store.problem?.hasPrefix("Only the longest-standing") == true); #expect(try member("Lee", in: "kart", store).onlyChat == nil)
        // It began a moment ago, and the app hasn't heard.
        await source.fail(with: nil); await source.limit("Sam", in: "g-kart")
        let why = "You can only chat here. To bring someone in, ask another member."
        #expect(await store.makeLink(sharingEverything: false, in: "kart") == nil && store.problem == why)
        #expect(await store.agentPrompt(for: "kart") == nil && store.problem == why)
        store.keep.newChats["g-kart"] = NewChat(title: "Paint"); await store.startChat(in: "g-kart")
        #expect(store.problem == why && store.keep.newChats["g-kart"]?.title == "Paint")
    }

    @Test func whatIsOpenWhenItBeginsClosesAndTheChatSaysWhy() async throws {
        let why = "You can only chat in Tiny Kart now. To bring someone in, ask another member."
        for (what, open) in [("inviting", { $0.invite(to: "sound") }), ("a new chat", { $0.show("sound"); $0.beginStarting(in: "g-kart") })] as [(String, @MainActor (ChatStore) -> Void)] {
            let source = await Sample.guests(), store = await loaded(source)
            store.keep.newChats["g-kart"] = NewChat(title: "Paint"); open(store)
            // Someone else's row changes nothing here.
            await source.limit("Lee", in: "g-kart"); await store.refreshGroups(); #expect(store.adding != nil || store.startingIn != nil, "\(what)")
            await source.limit("Sam", in: "g-kart"); await store.refreshGroups()
            #expect(store.adding == nil && store.startingIn == nil && store.selection == "sound" && store.problem == why, "\(what)")
            #expect(store.keep.newChats["g-kart"]?.title == "Paint", "\(what)")
            // Once.
            store.problem = nil; await store.refreshGroups(); #expect(store.problem == nil, "\(what)")
        }
        // From an iPhone's list, the first chat has the words.
        let source = await Sample.guests(), store = ChatStore(source: source); store.restsOnList = true; await store.load()
        store.beginStarting(in: "g-kart"); await source.limit("Sam", in: "g-kart"); await store.refreshGroups()
        #expect(store.startingIn == nil && store.selection == "kart" && store.problem == why)
    }

    @Test func theirRowSaysSo() async throws {
        let store = await loaded(await Sample.guests(you: true)), general = try #require(store.chat("kart"))
        let kit = try member("Kit", in: "kart", store)
        #expect(kit.detail() == "Invited by Robin · " + Member.onlyChats)
        #expect(kit.spoken.contains(Member.onlyChats) && general.me?.spoken.contains(Member.onlyChats) == true)
        // Wren is on Sam's computer, so Sam's row speaks for both.
        #expect(general.apart.map(\.name) == ["Sam", "Kit"] && general.groupedRoster[0].agents.first?.onlyChat == nil)
        // One with a computer of its own says it itself.
        var alone = Sample.kartGroup.room
        alone.members.append(Member(seat: "elsewhere", agent: "Pip", name: "Pip", kind: .agent, owner: "Lee")); alone.members[6].onlyChat = true; alone.members[6].canLimit = true
        #expect(alone.apart.map(\.name) == ["Pip"] && store.canLimit(alone.members[6], in: alone))
        alone.members[3].canLimit = true
        #expect(!store.canLimit(alone.members[3], in: alone), "Finch is on Robin's computer")
    }

    @Test func whoeverCanOnlyChatIsOfferedNothingToBringOthersWith() async throws {
        let source = await Sample.guests(you: true); await source.own(Sample.mine)
        let store = await loaded(source)
        for id in ["kart", "sound", "tracks"] {
            var chat = try #require(store.chat(id)); chat.agentsPaused = nil
            #expect(chat.isActive && !chat.canBring && !chat.canPauseAgents && !chat.canHushAgents && chat.canLimit == nil, "\(id)")
            #expect(store.missing(from: chat).isEmpty && !store.mentions("", in: chat, most: 20).contains(where: \.adds), "\(id)")
            #expect(chat.members.allSatisfy { !store.canLimit($0, in: chat) }, "\(id)")
        }
        #expect(store.group("g-kart")?.canBring == false && store.group("g-synth")?.canBring == true)
        store.show("Mika"); store.invite(to: "kart"); #expect(store.selection == "Mika" && store.adding == nil)
        store.invite(to: "synth"); #expect(store.selection == "synth" && store.adding == .both)
        // They still talk, look around and leave.
        store.show("sound"); store.keep.drafts["sound"] = "I can hear it."; await store.send(); #expect(store.problem == nil)
        // A chat by itself, with others in it.
        var mika = try #require(store.chat("Mika")); #expect(store.canAddChat(to: mika)); mika.onlyChat = true; #expect(!store.canAddChat(to: mika))
    }

    @Test func aNewChatOfTheirOwnStays() async {
        let store = await loaded(await Sample.guests(you: true))
        // Not in the group they are in, but in the other one.
        store.show("kart"); store.beginStarting(); #expect(store.startingIn == "g-synth")
        await store.leave(group: "g-synth")
        store.show("kart"); store.beginStarting(); #expect(store.starting && store.startingIn == nil)
    }

    @Test func speaksToTheCommand() async throws {
        let link = Asked(#"{"id":"l","url":"https://chat.example.org/join#l","history":"now","state":"open","mine":true,"only_chat":true}"#), source = CommandSource(runner: link)
        #expect(try await source.invite(to: "c1", sharingEverything: false, onlyChat: true).onlyChat == true)
        _ = try await source.invite(to: "c1", sharingEverything: true, onlyChat: false)
        try await source.invite(username: "lee", to: "g1", sharingEverything: false, onlyChat: true)
        try await source.setOnlyChat(seat: "s1", in: "g1", true); try await source.setOnlyChat(seat: "s1", in: "c1", false)
        _ = try? await source.agentPrompt(for: "c1", onlyChat: true); _ = try? await source.agentPrompt(for: "c1", onlyChat: false)
        #expect(await link.asked.map { $0.dropFirst().joined(separator: " ") } == ["invite c1 --history now --only-chat", "invite c1 --history all", "invite g1 --username lee --history now --only-chat", "only-chat g1 s1", "only-chat c1 s1 --off", "prompt c1 --only-chat", "prompt c1"])
        let group: ChatGroup = try CommandSource.read(Data(#"{"id":"g","title":"Tiny Kart","state":"active","can_limit":true,"members":[{"seat":"s1","name":"Kit","label":"Kit","kind":"person","state":"in","read_to":0,"only_chat":true,"can_limit":true}]}"#.utf8))
        #expect(group.room.canLimit == true && group.canBring && group.members[0].onlyChat == true && group.members[0].canLimit == true)
        let chat: Chat = try CommandSource.read(Data(#"{"id":"c","title":"Tiny Kart","state":"active","members":[],"unread":0,"pending":0,"head":0,"only_chat":true}"#.utf8))
        #expect(!chat.canBring && chat.canLimit == nil)
    }
}
