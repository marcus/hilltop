#if DEBUG
import UIKit

/// Made-up chats for pictures and checks. `HILLTOP_SCENE` picks one when the app opens, and `HILLTOP_LOOK` light or dark, whatever the simulator is.
enum Scenes {
    /// Settings is longer than a phone, and its devices are at the end.
    @MainActor static func showEndOfForm() {
        func form(in view: UIView) -> UICollectionView? { view as? UICollectionView ?? view.subviews.reversed().lazy.compactMap(form).first }
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard let page = window?.rootViewController?.presentedViewController?.view, let list = form(in: page) else { return }
        // Its height is a guess until the rows have been on screen.
        for _ in 0..<3 { list.contentOffset.y = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height; list.layoutIfNeeded() }
    }

    @MainActor static func store(_ scene: String) -> ChatStore {
        let newcomer = ["welcome", "welcome-removed", "already-use", "already-use-qr", "already-use-signin", "already-use-forgot", "join", "device-link-join", "link", "link-used"].contains(scene)
        let source: SampleSource
        switch scene {
        case "welcome", "welcome-removed", "already-use", "already-use-qr", "already-use-signin", "already-use-forgot", "join", "device-link-join", "link", "link-used": source = SampleSource()
        case "long", "long-group", "crowded-replies": source = long()
        case "many": source = many()
        case "far": source = far()
        case "sharing", "search-file", "picture", "waiting", "adding", "markup", "markup-numbers", "markup-back": source = Sample.sharing(corner: art.corner, three: art.three)
        case "sharing-thread", "waiting-thread": source = Sample.sharingInAThread(corner: art.corner, three: art.three)
        case "shapes": source = Sample.shapes(wide: art.wide, tall: art.tall, small: art.small, white: art.white, many: [art.corner] + art.three)
        case "decisions", "decisions-group", "decisions-12", "decisions-50", "decisions-whole":
            source = Sample.decisions(art.tall, members: scene == "decisions-12" ? 12 : ["decisions-50", "decisions-whole"].contains(scene) ? 50 : 4, whole: scene == "decisions-whole")
        case "shared", "shared-files", "shared-links", "shared-info": source = Sample.plenty([art.corner, art.tall, art.white] + art.three)
        case "pages", "pages-waiting": source = Sample.pages(corner: art.corner, small: art.small, three: art.three)
        case "picture-tall": source = Sample.tall(art.tall)
        case "troubles": source = Sample.troubles(corner: art.corner, other: art.three[0], damaged: art.torn)
        case "formatted": source = formatted()
        case "links", "diff", "folded": source = Sample.source()
        case "duplicate-names": source = Sample.duplicateNames()
        case "grouping-info": source = groupingInfo()
        case "full-list": source = SampleSource(name: "Sam", chats: [Sample.kart] + (0..<4).flatMap { n in Sample.others.map { var c = $0; c.id += "-\(n)"; return c } })
        case "news", "news-plain": source = Sample.announcement(scene == "news" ? art.wide : nil)
        case "ask-groups", "ask-groups-folded": source = Sample.groups()
        case let scene where scene.hasPrefix("ask-"):
            source = Sample.question(Sample.Ask(rawValue: String(scene.dropFirst(4))) ?? (scene == "ask-marked" ? .several : scene == "ask-opened" ? .asked : scene == "ask-viewer-chosen" ? .answered : scene == "ask-closing" ? .noted : scene == "ask-left" ? .decided : ["ask-set-marked", "ask-set-opened"].contains(scene) ? .set : scene == "ask-set-changing" ? .setAnswered : .asked), looks: art.looks)
        case "asked-first": source = SampleSource(name: "Sam", now: { Sample.now })
        case let scene where scene.hasPrefix("asked"): source = Sample.groups()
        case let scene where scene.hasPrefix("groups-many"): source = Sample.manyGroups()
        case "groups-browse-empty": source = Sample.groups(onlyGeneral: true)
        case "groups-looking": source = Sample.groups(flag: art.small.url)
        case let scene where scene.hasPrefix("groups"): source = Sample.groups()
        case let scene where scene.hasPrefix("hello"):
            source = Sample.hello(long: scene.hasSuffix("-long"), sent: scene.hasPrefix("hello-sent") || scene == "hello-seen", seen: scene == "hello-seen")
        case "failed": source = SampleSource(shut: ChatProblem(code: "failed", message: "Your chats couldn’t be opened."))
        default: source = Sample.source(fresh: ["empty", "tweet", "moving-first", "moving-meet"].contains(scene))
        }
        let store = ChatStore(source: source)
        store.now = { Sample.now }
        store.restsOnList = true
        store.keep.icon = "bird-3"
        store.keep.appearance = ProcessInfo.processInfo.environment["HILLTOP_LOOK"].flatMap(Appearance.init) ?? .auto
        if !newcomer { store.keep.name = "Sam" }
        if scene == "settings-name-waiting" { store.keep.myName = "Samantha" }
        // Closed with a chat open. The chat is there as soon as the list is.
        if scene.hasPrefix("reopened") { store.keep.selection = "kart" }
        if scene == "reopened-thread" { store.keep.threads["kart"] = "k1" }
        Task {
            await source.offer(Sample.invitation, link: Sample.link)
            await source.offer(Sample.deviceInvitation, link: Sample.deviceLink)
            while store.phase == .loading { try? await Task.sleep(for: .milliseconds(20)) }
            switch scene {
            case "ask-list": break
            case "news", "news-plain": store.show("kart")
            case "ask-groups", "ask-groups-folded":
                try? await Task.sleep(for: .milliseconds(400))
                await store.ask("Which look for the start screen? The menu needs one by Friday", in: "menu"); await store.ask("May I move the save files?", in: "tracks")
                if scene.hasSuffix("folded") { store.keep.folded = ["g-kart"] }
            case "ask-opened", "ask-set-opened":
                // It is new, and opens as from its notification.
                try? await Task.sleep(for: .milliseconds(600))
                if var chat = store.chats.first(where: { $0.id == "kart" }) { chat.unread = 1; await store.apply(.changed(chat)) }
                store.open(notified: "kart")
            case let scene where scene.hasPrefix("ask-"):
                store.show("kart"); while store.messages["kart"]?.isEmpty != false { try? await Task.sleep(for: .milliseconds(20)) }
                if scene == "ask-writing", let m = store.messages["kart"]?.last { try? await Task.sleep(for: .milliseconds(600)); store.write(on: m); store.write("Neither, but show me the first one ", on: m) }
                if scene == "ask-chosen" { store.answer("ask", with: nil, choices: [0]) }
                if scene == "ask-set-marked" { store.answer("ask", 0, with: nil, choices: [0]); store.answer("ask", 1, with: "But not before Friday", choices: [0]) }
                if scene == "ask-set-changing" { store.changeAnswers("ask") }
                if scene == "ask-left" { store.answer("ask", with: "With bolder sha", choices: nil) }
                if scene == "ask-marked" { store.answer("ask", with: nil, choices: [0, 1]) }
                if scene == "ask-closing" { try? await Task.sleep(for: .milliseconds(600)); store.beginClosing("ask"); store.keep.answering["ask"]?.choices = [0]; store.keep.answering["ask"]?.text = "Robin and I agreed on the call." }
                if scene == "ask-earlier" { store.selection = nil; try? await Task.sleep(for: .milliseconds(800)); try? await store.openAfterMore(source) }
                if scene == "ask-thread" { store.openThread("ask") }
                if scene.hasPrefix("ask-viewer") { try? await Task.sleep(for: .milliseconds(600)); store.viewChoice(0, of: "ask") }
            case "welcome-removed": store.removalNotice = "This device was removed from your account, and its chats were cleared."
            case "already-use": store.arrivalMode = .menu
            case "already-use-qr": store.arrivalMode = .scanQR
            case "already-use-signin": store.arrivalMode = .signIn
            case "already-use-forgot": store.arrivalMode = .forgotPassword
            case "settings-off": store.permission = .off
            case "settings-on": store.permission = .on
            case "settings-no-sound": store.permission = .on; store.keep.notificationSound = .none
            case "settings-name-long":
                try? await source.setName("Maximiliana Alexandrina Montgomery-Rodriguez of Tiny Kart Cup")
                await store.refreshProfile()
            case "settings-devices-in", "settings-devices-long", "settings-devices-noemail", "settings-devices-one", "settings-signout-one", "settings-signout", "settings-devices-new", "settings-devices-offline", "settings-remove-device", "settings-change-password", "settings-recovery-email", "settings-delete-account":
                let devices = [
                    DeviceInfo(id: "dev-iphone", name: "Sam’s \(PhoneDevicesSection.here)", kind: LocalDevice.current().kind, lastSeenAt: Sample.now.milliseconds, current: true),
                    DeviceInfo(id: "dev-mac", name: "Sam’s MacBook Pro", kind: "mac", lastSeenAt: Sample.now.milliseconds - 1_800_000),
                    DeviceInfo(id: "dev-linux", name: scene == "settings-devices-long" ? "The very old laptop that lives on the workbench beside the 3D printer" : "Workshop desktop", kind: "linux", lastSeenAt: Sample.now.milliseconds - 86_400_000 * 2),
                ]
                await source.configureAccount(username: "sam", email: scene == "settings-devices-noemail" ? nil : "sam@example.org", emailEnabled: true, devices: scene.hasSuffix("-one") ? [devices[0]] : devices); await source.setInvitations(open: true)
                await store.refreshAccount()
                if scene == "settings-devices-new" { store.deviceNotice = "New device added: Workshop desktop." }
                if scene == "settings-devices-offline" {
                    // Settings asks for the list when it opens, and here it never came.
                    try? await Task.sleep(for: .seconds(1)); store.devicesList = []; store.devicesLoaded = false
                    await store.apply(.connection(server: "https://chat.example.org", online: false))
                }
            case "settings-add-qr":
                await source.configureAccount(username: "sam", email: "sam@example.org", emailEnabled: true); await source.setInvitations(open: true)
                await store.refreshAccount()
                _ = await store.startPairing()
            case "settings-add-approve":
                await source.configureAccount(username: "sam", email: "sam@example.org", emailEnabled: true); await source.setInvitations(open: true)
                await store.refreshAccount()
                if let session = await store.startPairing() {
                    await source.simulatePairingRequest(id: session.id, name: "Sam’s Mac", kind: "mac")
                    await store.pollPairingStatus(id: session.id)
                }
            case "join": store.keep.name = "Sam"; await store.open(link: Sample.link)
            case "device-link-join": await store.open(link: Sample.deviceLink)
            case "duplicate-names": store.show("dup")
            case "link-used", "link-used-chats": await source.use(link: Sample.link); await store.open(link: Sample.link)
            case "settings-name-taken", "settings-name-taken-signin": await source.take(username: "robin")
            case "link": store.joining = .init(link: "")
            case "new": store.beginGroup()
            case "new-picked", "new-one": store.keep.newGroup = NewGroup(title: "Climbing on Saturday", people: store.known.prefix(2).map(\.id)); store.beginGroup()
            case "groups-folded": store.keep.folded = ["g-kart"]
            case "groups-many-folded": store.keep.folded = ["g0", "g1", "g2", "g3", "g4"]
            case "groups-pinned": store.setPinned("sound", true)
            case "groups-search": store.search = "robin"
            case "groups-new": store.beginStarting(in: "g-kart")
            case "groups-new-group": store.beginGroup()
            case "groups-card": store.show("Mika")
            case "groups-one", "groups-one-page": store.show("Sketchpad app"); if scene == "groups-one-page" { try? await Task.sleep(for: .milliseconds(300)); store.showInfo(ofGroup: ChatGroup.of("Sketchpad app")) }
            case "groups-page-add": store.showInfo(ofGroup: "g-kart"); try? await Task.sleep(for: .milliseconds(800)); store.add(to: "g-kart")
            case "groups-invited":
                if let chat = try? await source.start("Climbing", name: "Sam", icon: "bird-3") { await store.load(); try? await source.invite(person: "p-mika", to: chat.id, sharingEverything: false); store.show(chat.id) }
            case "groups-new-people": store.keep.newChats["g-kart"] = NewChat(title: "Skid marks", people: store.others(in: "g-kart").prefix(2).map(\.id), picks: true); store.beginStarting(in: "g-kart")
            case "groups-browse", "groups-browse-empty": store.browse("g-kart")
            case "groups-page": store.showInfo(ofGroup: "g-kart")
            case "groups-profile", "groups-my-profile":
                store.show("kart")
                try? await Task.sleep(for: .milliseconds(350))
                store.memberPage = MemberPage(room: "kart", member: scene == "groups-profile" ? "Robin/" : "Sam/")
            case "groups-general": store.show("kart")
            case "groups-looking": if let open = try? await source.openChats(in: "g-kart").first(where: { $0.id == "trailer" }) { store.visit(open, in: Sample.kartGroup) }
            case "groups-info", "groups-info-general", "groups-info-direct":
                store.show(["groups-info": "tracks", "groups-info-general": "kart"][scene] ?? "robin"); try? await Task.sleep(for: .milliseconds(300)); store.showsInfo = true
            case "groups-invite", "groups-invite-unlisted": store.show(scene == "groups-invite" ? "sound" : "tracks"); try? await Task.sleep(for: .milliseconds(300)); store.add(to: scene == "groups-invite" ? "sound" : "tracks")
            case "groups-everyone": store.show("kart"); store.keep.drafts["kart"] = "Build 48 is out. @e"
            case let scene where scene.hasPrefix("asked"):
                await source.configureAccount(username: "sam"); await source.setInvitations(open: scene == "asked-note" ? nil : true, asks: scene == "asked-note")
                if ["asked", "asked-first"].contains(scene) { for asking in (scene == "asked" ? Sample.invitations : [Sample.invitations[0]]).reversed() { await source.ask(asking) } }
                await store.refreshAccount(); await store.refreshInvitations()
                if scene == "asked-invite" { store.show("kart"); try? await Task.sleep(for: .milliseconds(300)); store.add(to: "g-kart") }
            case let scene where scene.hasPrefix("groups-agents"):
                await source.own(Sample.mine.map { var a = $0; if a.here == true { a.here = nil; a.device = "Sam’s Mac" }; return a }); await source.tell("Finch", listening: false); await store.load(); await store.refreshAgents()
                let bringing = ["groups-agents-bring": "kart", "groups-agents-bring-unlisted": "tracks", "groups-agents-add": "tracks"][scene]
                store.show(bringing ?? (scene == "groups-agents-mention" ? "tracks" : "kart"))
                if scene == "groups-agents-mention" { store.keep.drafts["tracks"] = "@w"; store.writing = "tracks" }
                try? await Task.sleep(for: .milliseconds(300))
                if let bringing { store.add(to: bringing == "kart" ? "g-kart" : bringing, agents: scene != "groups-agents-add"); break }
                if scene == "groups-agents-new" {
                    store.keep.newChats["g-kart"] = NewChat(title: "Windmill", people: store.others(in: "g-kart").filter { ["Lee", "Wren"].contains($0.name) }.map(\.id), picks: true); store.beginStarting(in: "g-kart"); break
                }
                if scene == "groups-agents-mention" { break }
                if scene == "groups-agents-info" { _ = await store.bring(Sample.mine[1], to: "kart"); store.showsInfo = true; break }
                guard let mine = store.messages["kart"]?.first(where: { $0.from?.isMe == true && $0.isTalk }) else { break }
                try? await source.say("The second one, with the bridge.", as: Sample.kartGroup.members[2], in: "kart", replyingTo: mine.id); try? await Task.sleep(for: .milliseconds(300))
                guard let now = store.messages["kart"]?.first(where: { $0.id == mine.id }) else { break }
                if scene == "groups-agents-asks" { store.deleting = now; break }
                store.delete(now); if scene == "groups-agents-thread" { store.reply(to: mine.id) }
            case "groups-left": await store.leave(group: "g-kart"); store.show("sound")
            case "empty", "tweet": store.show("editor")
            case "offline": await store.apply(.connection(server: "https://chat.example.org", online: false))
            case "badlink": store.joining = .init(link: ""); await store.open(link: "hello")
            case let scene where scene.hasPrefix("hello"):
                store.show("kart")
                if scene == "hello-file" { store.attach([.file(art.corner.url)]) }
            case "chat": store.show("kart")
            case "links", "diff", "folded":
                for (name, text) in scene == "links" ? Sample.linksTalk : scene == "diff" ? Sample.diffTalk : Sample.foldedTalk { try? await source.say(text, as: Sample.room.first { $0.name == name }!, in: "kart") }
                store.show("kart")
            case "draft": store.show("kart"); store.keep.drafts["kart"] = "I can draw the skid marks tonight.\nThen we can try it on Friday."
            case "writing": store.show("kart"); store.keep.drafts["kart"] = halfWritten
            case "writing-code": store.show("kart"); store.keep.drafts["kart"] = "> It slides on the last corner.\nThis one holds:\n```\nkart[\"drift_grip\"] = 0.7\nkart[\"camber\"] = 4\n```"
            case "writing-list": store.show("kart"); store.keep.drafts["kart"] = "- "
            case "writing-thread": store.show("kart"); store.reply(to: "k1"); store.keep.drafts["kart/k1"] = halfWritten
            case "sending":
                // What you send takes its time. It goes once you've scrolled up again. Then you send something from your Mac, and someone answers.
                store.show("kart"); await source.hold(true)
                @MainActor func until(_ so: @MainActor () async -> Bool) async { while await !so() { try? await Task.sleep(for: .milliseconds(50)) } }
                await until { await source.holding > 0 }; await until { store.atBottom }; await until { !store.atBottom }
                try? await Task.sleep(for: .seconds(4)); await source.hold(false)
                for (name, words) in [("Sam", "And one from my Mac."), ("Lee", "I can see both.")] {
                    try? await Task.sleep(for: .seconds(1)); try? await source.say(words, as: Sample.room.first { $0.name == name }!, in: "kart")
                }
            case "far": store.search = "Lap 120"
            case "search", "search-file", "search-nothing", "search-off":
                if scene == "search-off" { await source.stopSearch("Search isn’t available right now. This device may be full.") }
                store.search = ["search": "the", "search-file": "laps.csv", "search-nothing": "windmill"][scene] ?? "tiny"
            case let scene where scene.hasPrefix("decisions"):
                store.permission = .on
                store.show("kart")
                try? await Task.sleep(for: .milliseconds(300))
                if scene == "decisions-group" { store.showInfo(ofGroup: "g-kart") } else { store.showsInfo = true }
            case "info": store.show("kart"); _ = await store.makeLink(sharingEverything: false); store.showsInfo = true
            case "shared", "shared-files", "shared-links", "shared-info":
                store.show("kart"); store.showsInfo = true
                while store.shared["kart"] == nil { try? await Task.sleep(for: .milliseconds(20)) }
                try? await Task.sleep(for: .milliseconds(600)); store.sharedPage = ["shared": .pictures, "shared-files": .files, "shared-links": .links][scene]
            case "grouping-info": store.show("kart"); store.showsInfo = true
            case "add-offline": store.show("kart"); await store.apply(.connection(server: "https://chat.example.org", online: false)); try? await Task.sleep(for: .milliseconds(300)); store.add(to: store.selected!)
            case "add": store.show("kart"); try? await Task.sleep(for: .milliseconds(300)); store.add(to: store.selected!)
            case "info-link": store.show("kart"); store.showsInfo = true; try? await Task.sleep(for: .seconds(1)); await store.open(link: Sample.link)
            case "settings-link": try? await Task.sleep(for: .seconds(1)); await store.open(link: Sample.link)
            case "agents-answer", "agents-answer-draft":
                store.show("kart"); store.setPaused("kart", false)
                if scene.hasSuffix("draft") { store.keep.drafts["kart"] = "What if the last corner had a windmill you could drift through?\nI can sketch it tonight." }
            case "agents-info": store.show("kart"); store.showsInfo = true
            case "agents-name": store.show("kart"); store.reply(to: "k4")
            case "agents-not-seen", "editing", "editing-long":
                try? await source.say("@Finch and @Juniper, can one of you try it with rain?", as: Sample.room.first { $0.name == "Sam" }!, in: "kart")
                await store.load(); if scene == "agents-not-seen" { store.now = { Sample.now.addingTimeInterval(120) } }
                store.show("kart"); while store.messages["kart"]?.isEmpty != false { try? await Task.sleep(for: .milliseconds(20)) }
                guard scene != "agents-not-seen" else { break }
                try? await Task.sleep(for: .milliseconds(600)); store.editLast()
                if scene == "editing-long" { store.keep.edits["kart"]?.text = halfWritten }
            case "left": store.show("kart"); await store.leave()
            case "long", "many", "formatted", "sharing", "shapes", "pages": store.show("kart")
            case "pages-waiting":
                await source.know([LinkPreview(url: "https://kartclub.example/kerbs", host: "kartclub.example", title: "Kerbs, and how to use them", picture: .init(id: "kerbs", width: art.corner.width, height: art.corner.height, path: art.corner.url.path))])
                store.show("kart"); store.keep.drafts["kart"] = "One more: https://kartclub.example/kerbs"
            case "picture", "picture-tall": store.show("kart"); while store.gallery(in: nil).isEmpty { try? await Task.sleep(for: .milliseconds(20)) }; store.viewPicture(0)
            case "troubles": 
                store.show("kart"); while store.messages["kart"]?.isEmpty != false { try? await Task.sleep(for: .milliseconds(20)) }; store.openRow("stuckfile")
                if let going = store.messages["kart"]?.last { await store.apply(.progress(FileProgress(message: going.id, file: "going", done: 40_000_000, total: 64_000_000))) }
            case "sharing-thread": store.show("kart"); store.openThread("p1")
            case "waiting":
                store.show("kart"); store.attach([art.corner.url, art.tall.url, art.notes].map(Incoming.file)); await store.attached()
                store.keep.drafts["kart"] = "The corner from above, the menu, and what I changed."
            case "markup", "markup-numbers", "markup-back":
                store.show("kart"); store.attach([art.corner.url, art.tall.url].map(Incoming.file)); await store.attached()
                try? await Task.sleep(for: .milliseconds(600))
                store.markUp(store.waiting(in: "kart")[0], in: "kart")
                while store.marking?.editor == nil { try? await Task.sleep(for: .milliseconds(20)) }
                guard scene != "markup", let editor = store.marking?.editor else { break }
                try? await Task.sleep(for: .milliseconds(600)); editor.pick(.number)
                for (x, y) in [(420.0, 300.0), (900, 520), (1200, 250)] { editor.press(.init(at: CGPoint(x: x, y: y)), reach: 12); editor.lift() }
                if scene == "markup-back" { store.closeMarkUp() }
            case "adding":
                store.show("kart"); store.attach([.file(art.corner.url)]); await store.attached()
                store.attach([.photo { try await Task.sleep(for: .seconds(3600)); throw CancellationError() }])
                store.keep.drafts["kart"] = "The corner from above, and one from this morning."
            case "waiting-thread":
                store.show("kart"); store.openThread("p1"); store.attach([art.corner, art.white, art.three[1], art.small].map { .file($0.url) }, in: "p1"); await store.attached()
            case "new-replies", "crowded-replies": await answered(source); store.show("kart")
            case "thread": store.show("kart"); store.openThread("k1")
            case "replying", "replying-two", "replying-thread", "replying-thread-two":
                let thread = scene.hasPrefix("replying-thread") ? "k1" : nil
                for name in ["Finch", "Juniper"].prefix(scene.hasSuffix("two") ? 2 : 1) { try? await source.expect(replyFrom: Sample.room.first { $0.name == name }!, in: "kart", thread: thread) }
                await store.load(); store.show("kart"); if let thread { store.openThread(thread) }
            case "replying-live":
                // Finch says so and doesn’t answer, which nothing tells the app. Then Finch does. Once you’ve scrolled up, Juniper says so too.
                let opened = Date(), finch = Sample.room.first { $0.name == "Finch" }!, juniper = Sample.room.first { $0.name == "Juniper" }!
                func after(_ seconds: Double) -> Date { Sample.now.addingTimeInterval(Date().timeIntervalSince(opened) + seconds) }
                store.now = { after(0) }; store.show("kart")
                try? await Task.sleep(for: .seconds(3)); try? await source.expect(replyFrom: finch, in: "kart", until: after(5))
                try? await Task.sleep(for: .seconds(8)); try? await source.expect(replyFrom: finch, in: "kart", until: after(60))
                try? await Task.sleep(for: .seconds(6)); try? await source.say("The new skid marks are in.", as: finch, in: "kart")
                while store.atBottom { try? await Task.sleep(for: .milliseconds(50)) }
                try? await Task.sleep(for: .seconds(4)); try? await source.expect(replyFrom: juniper, in: "kart", until: after(6))
            case "moving":
                // All that moves in a chat, two seconds apart: you send, Finch answers, you react, Robin does too, both take it back, you send three, and ask agents to wait.
                let finch = Sample.room.first { $0.name == "Finch" }!, robin = Sample.room.first { $0.name == "Robin" }!
                func rest(_ seconds: Double = 2) async { try? await Task.sleep(for: .seconds(seconds)) }
                @MainActor func write(_ words: String) async { store.keep.drafts["kart"] = words; await rest(0.06); await store.send() }
                store.show("kart"); store.keep.drafts["kart"] = "The corner is in.\nTry it tonight?"; await rest(4); await store.send()
                await rest(); try? await source.expect(replyFrom: finch, in: "kart")
                await rest(); try? await source.say("Both corners hold now. I ran each of them twenty times, and the kart stays on the line at full speed.", as: finch, in: "kart")
                guard let last = store.newest else { return }
                await rest(); store.react("🎉", to: last)
                await rest(); _ = try? await source.react("🎉", to: last.id, in: "kart", as: robin)
                await rest(); store.react("🎉", to: last, remove: true); _ = try? await source.react("🎉", to: last.id, in: "kart", as: robin, remove: true)
                await rest(); for words in ["One.", "And two.", "That makes three."] { await write(words); await rest(0.06) }
                await rest(); store.setPaused("kart", false); await rest(); store.setPaused("kart", true)
                await rest(); store.keep.drafts["kart"] = "T"
            case "moving-first":
                store.show("editor"); store.keep.drafts["editor"] = "Shall we make the editor first?"; try? await Task.sleep(for: .seconds(4)); await store.send()
            case "moving-meet":
                // Robin is the first to join.
                store.show("editor"); try? await Task.sleep(for: .seconds(4)); try? await source.arrive(Sample.room.first { $0.name == "Robin" }!, in: "editor")
            case "moving-go", "tall":
                // You go to something short, to the same again, and to a line far down in something long.
                let finch = Sample.room.first { $0.name == "Finch" }!
                func laps(_ n: ClosedRange<Int>) -> String { n.map { "Lap \($0) held the line, and the kart never left the road." }.joined(separator: "\n\n") }
                try? await source.say(laps(1...30) + "\n\nThe windmill goes beside the last corner.\n\n" + laps(31...50) + "\n\n```\n" + (1...60).map { "gate(\($0))" }.joined(separator: "\n") + "\n```", as: finch, in: "kart")
                for i in 1...8 { try? await source.say("Good. That was number \(i).", as: Sample.room.first { $0.name == "Lee" }!, in: "kart") }
                if scene == "tall" { store.search = "windmill"; break }
                store.show("kart"); try? await Task.sleep(for: .seconds(4))
                for words in ["replayed", "replayed", "windmill"] { if let found = try? await source.search(words).messages.first { store.openFound(message: found) }; try? await Task.sleep(for: .seconds(3)) }
            case "moving-code":
                // Something to pull, and code that scrolls sideways.
                for text in ["```\nlet sideways = \"\(String(repeating: "a long line that goes on, ", count: 8))\"\nlet lap = 1\n```", "Try it with the wide one first, and then with the old corner. I can compare them tonight."] { try? await source.say(text, as: Sample.room.first { $0.name == "Lee" }!, in: "kart") }
                store.show("kart")
            case "moving-elsewhere":
                // You send a picture, a paragraph and more than the box shows, then a reply in a thread, where Finch answers.
                let finch = Sample.room.first { $0.name == "Finch" }!
                func rest(_ seconds: Double = 2) async { try? await Task.sleep(for: .seconds(seconds)) }
                store.show("kart"); store.attach([Incoming.file(art.corner.url)]); await store.attached(); store.keep.drafts["kart"] = "The corner from above."; await rest(4); await store.send()
                await rest(); for times in [4, 9] { store.keep.drafts["kart"] = String(repeating: "Raise the grip to 0.7 and the kart holds the line. ", count: times); await rest(); await store.send(); await rest() }
                store.openThread("k1"); store.keep.drafts["kart/k1"] = "The corner is in. Try it tonight?"; await rest(3); await store.send(in: "k1")
                await rest(); try? await source.expect(replyFrom: finch, in: "kart", thread: "k1")
                await rest(); try? await source.say("Both corners hold now.", as: finch, in: "kart", replyingTo: "k1")
            case "reactions", "reactions-many", "reactions-waiting", "reactions-thread":
                await reacted(source, many: scene == "reactions-many", waiting: scene == "reactions-waiting")
                await store.load(); store.show("kart"); if scene == "reactions-thread" { store.openThread("k1") }
            case "reactions-live":
                // Once you’ve scrolled up, Lee reacts further down.
                store.show("kart"); while store.atBottom { try? await Task.sleep(for: .milliseconds(50)) }
                try? await Task.sleep(for: .seconds(4)); _ = try? await source.react("👍", to: "k6", in: "kart", as: Sample.room.first { $0.name == "Lee" }!)
            case "thread-formatted":
                for m in (try? await formatted().messages("kart", thread: nil, before: nil, limit: 50)) ?? [] where m.isTalk {
                    try? await source.say(m.text, as: Sample.room.first { $0.name == "Lee" }!, in: "kart", replyingTo: "k1")
                }
                await store.load(); store.show("kart"); store.openThread("k1")
            case "thread-new": store.show("kart"); store.reply(to: "k5")
            case "thread-new-replies": await answered(source); store.show("kart"); store.openThread("k1")
            case "thread-draft":
                store.show("kart"); store.reply(to: "k1"); store.keep.alsoToChat = ["kart/k1"]
                store.keep.drafts["kart/k1"] = "Both, then. I’ll draw skid marks for the wide one and leave the old corner behind a ghost gate, so we can switch between them on Friday."
            case "thread-failed":
                store.show("kart"); store.reply(to: "k1"); store.keep.drafts["kart/k1"] = "Both, then."
                await source.fail(with: ChatProblem(code: "failed", message: "Hilltop couldn’t save your message. Check that your iPhone isn’t full and try again."))
                await store.send(in: "k1")
            case "thread-long", "also-in-chat":
                let lee = Sample.room.first { $0.name == "Lee" }!
                try? await source.say("The wide corner is in build 49. Please try it.", as: lee, in: "kart", replyingTo: "k1", alsoToChat: true)
                for i in 0..<14 {
                    let text = i == 9 ? "This one passes:\n```\ncorner = { \"radius\": 11.0, \"camber\": 4 }\n```\nAnd it *keeps* the shortcut." : ["Lap \(i + 1) was clean.", "I missed the gate on lap \(i + 1), but only just. The camera turned a moment too late."][i % 2]
                    try? await source.say(text, as: Sample.room.first { $0.name == ["Finch", "Juniper", "Robin"][i % 3] }!, in: "kart", replyingTo: "k1")
                }
                await store.load(); store.show("kart")
                if scene == "thread-long" { store.openThread("k1") }
            case "thread-ended": store.show("kart"); await store.leave(); store.openThread("k1")
            case "long-group": if let group = store.chat("kart").flatMap(store.group(of:)) { store.showInfo(ofGroup: group.id) }
            default: break
            }
        }
        return store
    }

    /// One emoji, several with counts, yours among them, some in a thread. Many of them, or one that waits for a connection.
    private static func reacted(_ source: SampleSource, many: Bool, waiting: Bool) async {
        func react(_ emoji: String, _ message: String, _ names: String..., pending: Bool = false) async {
            for name in names { _ = try? await source.react(emoji, to: message, in: "kart", as: Sample.room.first { $0.name == name }!, pending: pending) }
        }
        await react("👍", "k4", "Robin", "Sam", "Lee"); await react("🎉", "k4", "Juniper"); await react("👀", "k4", "Sam"); await react("❤️", "k4", "Lee", "Wren")
        await react("👍", "k5", "Robin"); await react("👍", "k1", "Lee", "Finch"); await react("😂", "k7", "Sam"); await react("👀", "k7", "Robin", "Juniper")
        if waiting { await react("👍", "k6", "Robin"); await react("🎉", "k6", "Sam", pending: true) }
        guard many else { return }
        for emoji in ["❤️", "😂", "👀", "🎉", "🏁", "🛞", "🔥", "🚀", "🙌", "👏", "🤔", "😮", "💯", "✅", "🎯", "🌵", "🏎️", "🛠️", "🎨", "🧪", "☕️", "👩‍💻", "👋🏽", "🇳🇱"] { await react(emoji, "k5", "Finch", "Lee") }
        await react("🏁", "k5", "Sam", "Robin")
    }

    /// Answers that came while you were away, in two threads whose messages are further up and in one under the last message.
    private static func answered(_ source: SampleSource) async {
        for (id, name, text) in [("k6", "Wren", "Done. It’s in build 49."), ("k5", "Robin", "That was the one I worried about."),
                                 ("k1", "Lee", "I’ll have the corner by ten."), ("k1", "Lee", "Two versions of it, so we can compare.")] {
            try? await source.say(text, as: Sample.room.first { $0.name == name }!, in: "kart", replyingTo: id)
        }
    }

    /// A full page of talk, in messages of every length. `HILLTOP_TURNS` makes it longer, and numbers each turn.
    private static func many() -> SampleSource {
        let turns = ProcessInfo.processInfo.environment["HILLTOP_TURNS"]
        let talk = (0..<Int(turns ?? "12")!).flatMap { turn in
            Sample.kartTalk.enumerated().map { i, m in
                var m = m
                m.id = "\(turn)-\(i)"; m.thread = nil; m.inChat = nil; m.replyTo = nil; m.pos = Int64(turn * 100 + i + 1); if i == 0, turns != nil { m.text += " Round \(turn)." }; m.at -= Int64(11 - turn) * 7_200_000
                return m
            }
        }
        return SampleSource(name: "Sam", chats: [Sample.kart] + Sample.others, messages: ["kart": talk])
    }

    /// Drawn the first time a scene needs them.
    @MainActor private struct Art {
        let corner, wide, tall, white, small, torn: Sample.Drawing, three: [Sample.Drawing], looks: [Sample.Drawing], notes: URL
        init() throws {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Hilltop drawings")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            corner = try Drawings.track("corner.png", 1600, 1000, in: folder)
            three = [try Drawings.track("wider.png", 1200, 900, in: folder, bend: 0.75, radius: 0.5), try Drawings.track("sand.png", 1200, 900, in: folder, grass: 0xD9B979, bend: 0.35, radius: 0.42),
                     try Drawings.track("night.png", 900, 1200, in: folder, grass: 0x2F5A55, road: 0x3A434E, bend: 0.6, radius: 0.3)]
            looks = [try Drawings.track("painterly.png", 1600, 1000, in: folder, bend: 0.7), try Drawings.track("pixel.png", 1600, 1000, in: folder, grass: 0x2F5A55, road: 0x3A434E, bend: 0.4),
                     try Drawings.track("flat.png", 1600, 1000, in: folder, grass: 0xD9B979, bend: 0.55, radius: 0.4)]
            wide = try Drawings.track("whole-track.png", 3200, 600, in: folder, bend: 0.8); tall = try Drawings.menu("menu.png", in: folder)
            white = try Drawings.sketch("sketch.png", in: folder); small = try Drawings.flag("flag.png", in: folder)
            notes = folder.appendingPathComponent("drift notes.txt"); try Data("Raise the grip to 0.7\n".utf8).write(to: notes)
            let broken = folder.appendingPathComponent("torn.png"); try Data("torn".utf8).write(to: broken)
            torn = Sample.Drawing(name: "torn.png", url: broken, width: 1200, height: 900)
        }
    }
    @MainActor private static let art = try! Art()

    private static let halfWritten = "The last corner is **much** better. I changed `drift_grip` and *both* gates, as in [the plan](https://example.org/plan):\n1. Raise the grip\n2. Move the second gate"

    /// Everything someone can write: a heading, a link, a quote, code, a table and a list.
    private static func formatted() -> SampleSource {
        var talk = Sample.kartTalk
        let last = talk.count - 1
        talk[last].text = """
        ## What changed
        I raised `drift_grip`, following [the plan](https://example.org/plan). See also [example.com](https://example.org/elsewhere).
        > Can we fix that before Friday’s build?
        > It slides on the last corner.

        ```python
        # Grip on the last corner
        kart = {"drift_grip": 0.7}  # was 0.55
        ```
        | Idea | Clean laps |
        |:--|--:|
        | Slow the kart down | 91% |
        | **Raise the grip** | 94% |
        1. Play it ten times
        """
        return SampleSource(name: "Sam", chats: [Sample.kart] + Sample.others, messages: ["kart": talk])
    }

    private static func groupingInfo() -> SampleSource {
        var taken: [String] = []
        func pick(_ kind: Member.Kind, _ id: String) -> String {
            let icon = IconCatalog.pick(for: kind, id: id, taken: taken)
            taken.append(icon)
            return icon
        }
        let sam = Member(seat: "s-sam", name: "Sam", icon: pick(.person, "Sam"), kind: .person, mine: true, readTo: 8)
        let wren = Member(seat: "s-sam", agent: "Wren", name: "Wren", icon: pick(.agent, "Wren"), kind: .agent, owner: "Sam", mine: true, readTo: 8, deviceName: "studio")
        let pixel = Member(seat: "s-pixel", agent: "Pixel", name: "Pixel", icon: pick(.agent, "Pixel"), kind: .agent, owner: "Sam", readTo: 8, canRemove: true)
        let robin = Member(seat: "s-robin", name: "Robin", icon: pick(.person, "Robin"), kind: .person, invitedBy: "Sam", readTo: 8, canRemove: true)
        let finch = Member(seat: "s-remote-finch", agent: "Finch", name: "Finch", icon: pick(.agent, "Finch"), kind: .agent, owner: "Robin", invitedBy: "Robin", readTo: 8, canRemove: true)
        let lee = Member(seat: "s-lee", name: "Lee", icon: pick(.person, "Lee"), kind: .person, invitedBy: "Robin", readTo: 8, canRemove: true)
        let comet = Member(seat: "s-comet", agent: "Comet", name: "Comet", icon: pick(.agent, "Comet"), kind: .agent, owner: "Mika", readTo: 8, canRemove: true)

        var chat = Sample.kart
        chat.members = [sam, wren, pixel, robin, finch, lee, comet]
        return SampleSource(name: "Sam", chats: [chat] + Sample.others, messages: ["kart": Sample.kartTalk], now: { Sample.now })
    }

    private static func far() -> SampleSource {
        var kart = Sample.kart
        let talk = (1...400).map { i in Message(id: "k\(i)", chat: "kart", pos: Int64(i), at: Sample.now.milliseconds - Int64((400 - i) * 400_000), kind: "message", from: Sample.kartTalk[(i / 2) % 2].from, text: "Lap \(i) slides wide on the last corner." + String(repeating: " Raising the drift grip keeps the speed.", count: (i * 7) % 6)) }
        kart.head = 400; kart.last = talk.last
        return SampleSource(name: "Sam", chats: [kart] + Sample.others, messages: ["kart": talk])
    }
    private static func long() -> SampleSource {
        var chat = Sample.kart
        chat.title = "Tiny Kart track design, playtesting and the Friday build list"
        for name in ["Avery Montgomery-Rodriguez", "Cleo", "Marin", "Noor", "Tove", "Iris"] {
            chat.members.append(Member(seat: name, name: name, kind: .person, invitedBy: "Robin", canRemove: true))
        }
        return SampleSource(name: "Sam", chats: [chat] + Sample.others, messages: ["kart": Sample.kartTalk])
    }
}
#endif
