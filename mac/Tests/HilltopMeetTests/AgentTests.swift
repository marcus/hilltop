import Foundation
@testable import HilltopMeet
import Testing

@MainActor @Suite struct AgentTests {
    private func loaded(_ source: SampleSource) async -> ChatStore {
        let store = ChatStore(source: source); store.now = { Sample.now }
        await store.load(); await store.refreshAgents()
        return store
    }
    private let all = Sample.kartGroup.members
    private func id(_ name: String) -> Member.ID { all.first { $0.name == name }!.id }

    @Test func anUnlistedChatNeedsTheAgentsPerson() {
        // Yours can come anywhere you are.
        #expect(all.stranded([id("Wren"), id("Finch"), id("Lee")]).map(\.name) == ["Finch"])
        #expect(all.stranded([id("Finch"), id("Robin")]).isEmpty)
        #expect(all.stranded([id("Finch")], beside: all.filter { $0.name == "Robin" }).isEmpty)
    }

    @Test func pickingAnAgentNeverOpensAnUnlistedChat() {
        // By itself, Finch can only be in an open one.
        #expect(NewChat(people: [id("Finch")]).isOpen(among: all) && !NewChat(people: [id("Wren")]).isOpen(among: all))
        let both = NewChat(people: [id("Robin"), id("Finch")])
        #expect(!both.isOpen(among: all))
        // Taking Robin out takes Finch out too, and the chat isn't open with Finch in it all of a sudden.
        var less = both; less.people = [id("Finch")]
        #expect(less.settled(from: both, among: all).people.isEmpty)
        // The same when someone chooses Unlisted.
        var open = NewChat(title: "Sound", people: [id("Finch"), id("Lee")]); let was = open
        open.chosen = false
        #expect(was.isOpen(among: all) && open.settled(from: was, among: all).people == [id("Lee")])
        var opened = both; opened.chosen = true
        #expect(opened.settled(from: both, among: all).people == both.people)
    }

    @Test func namingAnAgentThatIsntHereAddsIt() async throws {
        let source = Sample.groups(), store = await loaded(source)
        store.show("tracks"); await store.reload("tracks")
        let chat = try #require(store.selected)
        #expect(store.mentions("wr", in: chat, most: 6).map(\.label) == ["Add Wren"])
        // Also with the whole name there. For someone who is here, that is the end of it.
        #expect(store.mentions("Wren", in: chat, most: 6).map(\.adds) == [true] && store.mentions("Lee", in: chat, most: 6).isEmpty)
        // Robin isn't in this one, so Finch can't be.
        #expect(store.mentions("fi", in: chat, most: 6).isEmpty)
        #expect(store.cannotAdd(all.first { $0.name == "Finch" }!, to: chat) == "Only with Robin")
        #expect(store.mentions("fi", in: store.chat("sound")!, most: 6).map(\.label) == ["Add Finch"])
        // It is there by the time the message is.
        store.add(named: store.mentions("wr", in: chat, most: 6)[0].member, in: nil)
        store.keep.drafts["tracks"] = "@Wren can you draw the windmill?"; await store.send()
        #expect(store.selected?.members.contains { $0.name == "Wren" } == true)
        #expect(try await source.messages("tracks", thread: nil, before: nil, limit: 9).last?.mentions?.map(\.name) == ["Wren"])
    }

    @Test func bringsOneOfYours() async throws {
        let source = Sample.groups(); await source.own(Sample.mine)
        let store = await loaded(source)
        // Wren is in General already.
        #expect(store.agents(outside: store.chat("kart")!).map(\.name) == ["Scout"])
        #expect(store.agents.map(\.detail) == ["On this Mac", "Workshop desktop"])
        store.show("kart")
        #expect(await store.bring(store.agents[1], to: "kart"))
        let scout = try #require(store.selected?.members.first { $0.name == "Scout" })
        #expect(scout.absence == Member.notHere && scout.detail(nested: true) == "Agent · Workshop desktop · \(Member.notHere)" && scout.isMyAgent)
        #expect(store.agents(outside: store.chat("kart")!).isEmpty)
    }

    @Test func takingYourAgentOutOfTheGroupLeavesYouInIt() async throws {
        let source = Sample.groups(), store = await loaded(source)
        await store.remove(all.first { $0.name == "Wren" }!, fromGroup: "g-kart")
        #expect(store.problem == nil && store.group("g-kart")?.isActive == true)
        #expect(store.group("g-kart")?.members.map(\.name) == ["Sam", "Robin", "Finch", "Lee", "Kit"])
        #expect(store.chats.filter { $0.group == "g-kart" }.allSatisfy { chat in chat.me != nil && !chat.members.contains { $0.name == "Wren" } })
    }

    @Test func deletingLeavesOnlyWhatHasReplies() async throws {
        let source = Sample.groups(), store = await loaded(source)
        store.show("kart"); await store.reload("kart")
        let mine = try #require(store.messages["kart"]?.first { $0.from?.isMe == true })
        #expect(mine.canDelete(in: store.selected!) && !store.messages["kart"]![0].canDelete(in: store.selected!))
        store.edit(mine)
        try await source.say("On it.", as: Sample.kartGroup.members[2], in: "kart", replyingTo: mine.id); await store.reload("kart")
        store.delete(try #require(store.messages["kart"]?.first { $0.id == mine.id }))
        // At once, before the command has answered.
        let left = try #require(store.messages["kart"]?.first { $0.id == mine.id })
        #expect(left.deleted == true && left.text.isEmpty && left.mentions == nil && left.replies?.count == 1 && !left.canDelete(in: store.selected!))
        #expect(store.keep.edits.isEmpty)
        // One without replies is gone.
        store.keep.drafts["kart"] = "Never mind."; await store.send()
        let sent = try #require(store.messages["kart"]?.last { $0.isTalk })
        store.delete(sent)
        #expect(store.messages["kart"]?.contains { $0.id == sent.id } == false)
        try await Task.sleep(for: .milliseconds(50))
        #expect(try await source.messages("kart", thread: nil, before: nil, limit: 99).contains { $0.id == sent.id } == false)
    }

    @Test func aMessageThatCouldNotBeDeletedComesBack() async throws {
        let source = Sample.groups(), store = await loaded(source)
        store.show("kart"); await store.reload("kart")
        let before = store.messages["kart"], mine = try #require(before?.first { $0.from?.isMe == true })
        await source.fail(with: ChatProblem(code: "offline", message: "You’re not connected."))
        store.delete(mine)
        #expect(store.messages["kart"]?.contains { $0.id == mine.id } == false)
        for _ in 0..<50 where store.problem == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(store.messages["kart"] == before && store.problem == "You’re not connected.")
    }

    @Test func aNameThatIsThereIsNotBeingTyped() {
        func typed(_ words: String) -> String? {
            let place = (words as NSString).range(of: "|").location, s = words.replacingOccurrences(of: "|", with: "") as NSString
            return Mention.range(in: s, before: place).map(s.substring)
        }
        #expect(typed("@|") == "@" && typed("ask @Ju|") == "@Ju" && typed("@| look") == "@" && typed("(@Ju|)") == "@Ju")
        // A reply to an agent begins with its name, and a tap can put you anywhere in it.
        #expect(typed("@|Juniper ") == nil && typed("@Jun|iper ") == nil)
        #expect(typed("sam@ex|") == nil && typed("@Ju\n|") == nil && typed("|@Ju") == nil)
    }

    @Test func anAgentWhoseIDChangedStillComes() async throws {
        let source = Sample.groups(), store = await loaded(source)
        await source.own([MyAgent(id: "old", name: "Pip"), MyAgent(id: "b", name: "Marlow")]); await store.refreshAgents()
        let pip = store.agents[0], marlow = store.agents[1]
        await source.own([MyAgent(id: "other", name: "Pip", device: "Laptop"), MyAgent(id: "new", name: "Pip")])
        #expect(await store.bring(pip, to: "kart") && store.problem == nil)
        #expect(store.chats.first { $0.id == "kart" }?.members.first { $0.name == "Pip" }?.deviceName == nil)
        #expect(await store.bring(marlow, to: "kart") == false && store.problem == "Marlow is no longer one of your agents.")
    }

    @Test func aThreadWithNothingLeftCloses() async throws {
        let store = await loaded(Sample.groups())
        store.show("kart"); await store.reload("kart")
        let mine = try #require(store.messages["kart"]?.first { $0.from?.isMe == true })
        store.reply(to: mine.id); await store.reload("kart/" + mine.id)
        store.delete(mine)
        #expect(store.thread == nil)
        // With replies it stays open, also while they are still on their way.
        var first = mine.withoutWords; first.replies = Replies(count: 1, lastAt: 1, from: [])
        store.reply(to: mine.id); store.messages["kart/" + mine.id] = [first]; store.replace(first)
        #expect(store.thread == mine.id)
    }

    @Test func readsWhatTheCommandSays() throws {
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let mine = try decoder.decode([MyAgent].self, from: Data(#"[{"id":"a1","name":"Wren","icon":"sky-5","device":"Sam’s Mac","here":true,"listening":true,"chats":["c1"],"groups":["g"]},{"id":"a2","name":"Scout","device":"Workshop desktop"},{"id":"a3","name":"Pip","here":true,"listening":false}]"#.utf8))
        // Nobody here can know that of one on another device.
        #expect(mine.map(\.detail) == ["On this Mac", "Workshop desktop", "On this Mac · \(Member.notListening)"])
        let finch = try decoder.decode(Member.self, from: Data(#"{"seat":"s2","agent":"Finch","name":"Finch","label":"Finch (Robin’s agent)","kind":"agent","owner":"Robin","state":"active","read_to":0,"listening":false}"#.utf8))
        #expect(finch.whose == "Robin’s agent · \(Member.notListening)" && finch.address == "s2:Finch")
    }
}
