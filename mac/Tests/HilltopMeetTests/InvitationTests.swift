import Foundation
@testable import HilltopMeet
import Testing
import UserNotifications

@MainActor private final class Told: Notifying {
    var shown: [String] = [], cleared: [String] = []
    func ask() {}
    func show(_ notice: Notice) {}
    func clear(_ chat: Chat.ID) {}
    func show(_ invitation: PersonalInvitation) { shown.append(invitation.id) }
    func clear(invitation: PersonalInvitation.ID) { cleared.append(invitation) }
}
private actor Commands: CommandRunner {
    var asked: [[String]] = []
    let answer: String
    init(_ answer: String) { self.answer = answer }
    func run(_ arguments: [String], input: String?) -> Data { asked.append(arguments); return Data(answer.utf8) }
    nonisolated func lines(_ arguments: [String]) -> AsyncStream<Data> { AsyncStream { for line in answer.split(separator: "\n") { $0.yield(Data(line.utf8)) }; $0.finish() } }
}

/// Answers when it is let go.
private actor Held: CommandRunner {
    private var waiting: CheckedContinuation<Void, Never>?
    var isAsked: Bool { waiting != nil }
    func letGo() { waiting?.resume(); waiting = nil }
    func run(_ arguments: [String], input: String?) async -> Data {
        await withCheckedContinuation { waiting = $0 }
        return Data((arguments.contains("devices") ? #"{"devices":[{"id":"d","name":"Mac","kind":"mac","created_at":1,"last_seen_at":1,"current":true}],"devices_rev":1}"# : #"[{"id":"i1","group_title":"Comic Reader"}]"#).utf8)
    }
    nonisolated func lines(_ arguments: [String]) -> AsyncStream<Data> { AsyncStream { $0.finish() } }
}

@MainActor @Suite struct InvitationTests {
    private func signedIn(_ source: SampleSource = Sample.groups()) async -> (ChatStore, SampleSource, Told) {
        await source.configureAccount(username: "sam")
        let store = ChatStore(source: source), told = Told(); store.now = { Sample.now }; store.notifier = told
        await store.load(); await store.refreshAccount()
        return (store, source, told)
    }
    private let juniper = Sample.invitations[0]

    @Test func joiningGoesThere() async throws {
        let (store, source, told) = await signedIn()
        await source.ask(juniper); store.arrived(juniper); store.arrived(juniper)
        #expect(store.invitations == [juniper] && told.shown == ["i1"] && juniper.line == "Juniper (@juniper) invited you")
        await store.accept("i1")
        #expect(store.invitations.isEmpty && told.cleared.contains("i1"))
        #expect(store.selected.flatMap(store.group(of:))?.title == "Comic Reader")
    }

    @Test func oneInSightDoesntNotify() async {
        let (store, _, told) = await signedIn()
        store.isWatching = true; store.arrived(juniper)
        #expect(told.shown.isEmpty)
        // An iPhone with a chat open doesn't show the list.
        store.restsOnList = true; store.show("kart"); store.arrived(Sample.invitations[1])
        #expect(told.shown == ["i2"])
        store.showInvitations(); #expect(store.selection == nil && store.seesInvitations)
    }

    @Test func ignoredGoesAtOnceAndComesBackIfItCouldNot() async {
        let (store, source, _) = await signedIn()
        for i in Sample.invitations { await source.ask(i); store.arrived(i) }
        await store.ignore("i1")
        #expect(store.invitations.map(\.id) == ["i2"])
        await source.fail(with: ChatProblem(code: "offline", message: "You’re not connected."))
        await store.ignore("i2")
        #expect(store.invitations.map(\.id) == ["i2"] && store.invitationProblem?.why == "You’re not connected.")
    }

    @Test func answeredOnAnotherDeviceLeavesHereToo() async {
        let (store, _, told) = await signedIn()
        store.arrived(juniper); var over = juniper; over.state = "gone"; store.arrived(over)
        #expect(store.invitations.isEmpty && told.cleared == ["i1"])
        store.arrived(juniper); await store.refreshInvitations()
        #expect(store.invitations.isEmpty)
    }

    @Test func oneThatEndedSaysSoUntilYouIgnoreIt() async {
        let (store, source, _) = await signedIn()
        store.arrived(juniper)
        await store.accept("i1")
        var over = juniper; over.state = "gone"; store.arrived(over)
        #expect(store.invitations == [juniper] && store.invitationProblem?.why.contains("has ended") == true)
        await source.fail(with: ChatProblem(code: "no_invitation", message: "This invitation has ended."))
        await store.ignore("i1")
        #expect(store.invitations.isEmpty && store.invitationProblem == nil)
    }

    @Test func aPushSaysWhoAsks() throws {
        func content(_ json: String) throws -> UNNotificationContent {
            let view: PushWakeView = try CommandSource.read(Data(json.utf8)), original = UNMutableNotificationContent()
            original.body = "New message"
            return view.notification(original, delivered: [], sound: .system).content
        }
        let known = try content(#"{"found":true,"should_notify":true,"already_read":false,"unread_total":2,"device_removed":false,"invitations":[{"id":"i1","group_title":"Comic Reader","from":"Juniper","username":"juniper"}]}"#)
        #expect(known.title == "Comic Reader" && known.body == "Juniper (@juniper) invited you" && known.categoryIdentifier == InviteAction.category)
        #expect(known.userInfo["invitation"] as? String == "i1" && known.badge == 2 && known.sound != nil)
        // It can't be answered there before anyone knows what it is.
        let offline = try content(#"{"found":true,"should_notify":true,"already_read":false,"unread_total":0,"device_removed":false,"offline":true}"#)
        #expect(offline.body == "New invitation" && offline.categoryIdentifier.isEmpty && offline.userInfo["invitation"] != nil)
        let chat = try content(#"{"found":true,"chat":"kart","should_notify":true,"already_read":false,"unread_total":1,"offline":true}"#)
        #expect(chat.body == "New message" && chat.userInfo["invitation"] == nil)
    }

    @Test func anotherDeviceAnswersTheQuestion() async {
        let (store, _, _) = await signedIn()
        var asks = store.account; asks.openToInvitations = nil; asks.askInvitations = true
        await store.apply(.account(asks)); #expect(store.asksAboutInvitations)
        asks.askInvitations = nil; asks.openToInvitations = true
        await store.apply(.account(asks)); #expect(!store.asksAboutInvitations && store.account.openToInvitations == true)
    }

    @Test func joiningFromANotificationWaitsForTheList() async throws {
        let source = Sample.groups(); await source.configureAccount(username: "sam"); await source.ask(juniper)
        let store = ChatStore(source: source); store.now = { Sample.now }
        await store.accept("i1")
        #expect(store.invitations.isEmpty && store.selection == nil)
        await store.load()
        for _ in 0..<100 where store.selected?.group != "g-i1" { try await Task.sleep(for: .milliseconds(10)) }
        #expect(store.selected?.group == "g-i1")
    }

    @Test func invitesByUsername() async {
        let (store, source, _) = await signedIn()
        #expect(ChatStore.username(" @Lee ") == "Lee")
        #expect(await store.bring(.init(username: "Juniper"), to: "kart", sharingEverything: false).problem == nil)
        #expect(await source.sentTo == ["juniper"])
        for _ in 0..<100 where store.links["g-kart"]?.isEmpty != false { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(store.links["g-kart"]?.last?.audienceLabel == "For @juniper")
        #expect(await store.bring(.init(username: "nobody"), to: "kart", sharingEverything: false).problem == "Nobody with that username can be invited.")
        #expect(store.problem == nil)
    }

    @Test func asksOnceWhetherPeopleMay() async {
        let (store, source, _) = await signedIn()
        #expect(!store.asksAboutInvitations)
        await source.setInvitations(open: nil, asks: true); await store.refreshAccount()
        #expect(store.asksAboutInvitations)
        await store.setOpenToInvitations(false); await store.refreshAccount()
        #expect(!store.asksAboutInvitations && store.account.openToInvitations != true)
        await store.setOpenToInvitations(true); await store.refreshAccount()
        #expect(store.account.openToInvitations == true)
        // It stays as it was when it can't be changed.
        await source.fail(with: ChatProblem(code: "offline", message: "You’re not connected."))
        await store.setOpenToInvitations(false)
        #expect(store.account.openToInvitations == true && store.accountProblem == "You’re not connected.")
    }

    @Test func withoutAnAccountThereIsNothing() async {
        let source = Sample.groups(), store = ChatStore(source: source); store.now = { Sample.now }
        await source.ask(juniper); await store.load(); await store.refreshInvitations()
        #expect(store.invitations.isEmpty && !store.asksAboutInvitations && !store.isSignedIn)
    }

    @Test func whatComesAfterYouLeftTheAccountIsDropped() async throws {
        for refresh in [{ await $0.refreshInvitations() }, { await $0.refreshDevices() }] as [@MainActor (ChatStore) async -> Void] {
            let held = Held(), store = ChatStore(source: CommandSource(runner: held))
            store.account = AccountView(signedIn: true, username: "sam")
            let asking = Task { await refresh(store) }
            while await !held.isAsked { await Task.yield() }
            store.clearLocalAccountState(notice: nil)
            await held.letGo(); await asking.value
            #expect(store.invitations.isEmpty && !store.devicesLoaded)
        }
    }

    @Test func newsWhileTheListIsOnItsWayCounts() async {
        let source = SlowList(Sample.groups()), store = ChatStore(source: source); store.now = { Sample.now }
        await source.real.configureAccount(username: "sam"); await source.real.ask(juniper)
        await store.load(); await store.refreshAccount(); await store.refreshInvitations()
        #expect(store.invitations == [juniper])
        func meanwhile(_ news: () async -> Void) async {
            await source.hold(.invitations)
            let asking = Task { await store.refreshInvitations() }
            while await !source.isHolding { await Task.yield() }
            await news(); await source.hold(nil); await asking.value
        }
        // One that comes isn't lost, and one that goes doesn't come back.
        await meanwhile { await source.real.ask(Sample.invitations[1]); store.arrived(Sample.invitations[1]) }
        #expect(Set(store.invitations.map(\.id)) == ["i1", "i2"])
        await meanwhile { try? await source.real.ignore("i1"); var gone = juniper; gone.state = "gone"; store.arrived(gone) }
        #expect(store.invitations.map(\.id) == ["i2"])
    }

    @Test func speaksToTheCommand() async throws {
        let list = Commands(#"[{"id":"i1","group_title":"Comic Reader","from":"Juniper","username":"juniper","server":"https://chat.example.org","at":5}]"#)
        #expect(try await CommandSource(runner: list).invitations().map(\.line) == ["Juniper (@juniper) invited you"])
        let sent = Commands(#"{"username":"lee","state":"sent"}"#)
        try await CommandSource(runner: sent).invite(username: "lee", to: "g1", sharingEverything: false)
        #expect(await sent.asked == [["--json", "invite", "g1", "--username", "lee", "--history", "now"]])
        let asked = Commands(#"{"id":"l1","history":"now","state":"open","mine":true,"for_person":{"name":"Lee","contact":"c-lee"}}"#)
        try await CommandSource(runner: asked).invite(person: "c-lee", to: "g1", sharingEverything: true)
        #expect(await asked.asked == [["--json", "invite", "g1", "--to", "c-lee", "--history", "all"]])
        let heard = Commands(#"{"type":"invitation","invitation":{"id":"i1","group_title":"Comic Reader","from":"Juniper","username":"juniper"}}"# + "\n"
            + #"{"type":"invitation","invitation":{"id":"i1","state":"gone"}}"# + "\n" + #"{"type":"account","account":{"signed_in":true,"username":"sam","ask_invitations":true}}"#)
        var said: [String] = []
        for await event in try CommandSource(runner: heard).events() {
            switch event {
            case .invitation(let i): said.append(i.isGone ? "gone" : i.title)
            case .account(let a): said.append("asks \(a.askInvitations == true)")
            default: break
            }
        }
        #expect(said == ["Comic Reader", "gone", "asks true"])
        let link: InviteLink = try CommandSource.read(Data(#"{"id":"l","history":"now","state":"open","mine":true,"for_username":"lee"}"#.utf8))
        #expect(link.audienceLabel == "For @lee")
        let account = Commands(#"{"signed_in":true,"username":"sam","open_to_invitations":true}"#)
        #expect(try await CommandSource(runner: account).setOpenToInvitations(true).openToInvitations == true)
        #expect(await account.asked == [["--json", "account", "invitations", "on"]])
    }
}
