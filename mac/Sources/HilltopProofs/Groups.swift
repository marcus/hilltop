import AppKit
@testable import HilltopMeet
import SwiftUI

/// Groups in the list, their pages and sheets.
@MainActor func groups(to out: URL) async throws {
    let small = NSSize(width: 760, height: 520), tall = NSSize(width: 980, height: 1070), kart = "g-kart"
    func fresh() async -> ChatStore { await store(Sample.groups()) }
    func window(_ s: ChatStore, _ name: String, _ size: NSSize = NSSize(width: 980, height: 680)) async throws {
        try await Task.sleep(for: .milliseconds(100)); try await shoot(MainWindow(store: s), name, to: out, size: size)
    }
    func sheet(_ view: some View, _ name: String, _ height: CGFloat) async throws { try await shoot(onWindow(view), name, to: out, size: NSSize(width: 420, height: height)) }

    // The list.
    var s = await fresh()
    try await window(s, "list"); try await window(s, "list-minimum", small)
    try await shoot(MainWindow(store: s).environment(\.previewPointer, true), "list-pointer", to: out)
    try await shoot(MainWindow(store: s).dynamicTypeSize(.accessibility2), "list-large-text", to: out)
    s.keep.folded = [kart]; s.show("presets"); try await window(s, "list-folded")
    s.keep.folded = []; s.keep.sidebarCollapsed = true; s.show("tracks"); try await window(s, "list-collapsed")
    try await shoot(onWindow(GroupTileChats(store: s, group: s.group(kart)!) {} askToLeave: {}), "list-collapsed-chats", to: out, size: NSSize(width: 240, height: 320))
    s.keep.sidebarCollapsed = false; s.setPinned("sound", true); s.setPinned("Mika", true); try await window(s, "list-pinned")
    s.search = "robin"; try await window(s, "search")
    let many = await store(Sample.manyGroups())
    try await window(many, "many", tall)
    many.keep.folded = Set(many.groups.map(\.id)); try await window(many, "many-folded")

    // Chat Info and the group's page.
    s = await fresh()
    s.showsInfo = true; try await window(s, "info-general")
    s.showInfo(ofGroup: kart); _ = await s.makeLink(sharingEverything: false, in: kart); try await window(s, "group-page"); try await window(s, "group-page-tall", tall); try await window(s, "group-page-minimum", small)
    s.showInfo(of: "tracks"); try await window(s, "info-unlisted")
    s.showInfo(of: "robin"); try await window(s, "info-direct")
    // One chat is all there is to these.
    s.show("Sketchpad app"); s.showsInfo = false; try await window(s, "one-chat")
    s.showInfo(ofGroup: ChatGroup.of("Sketchpad app")); try await window(s, "one-chat-page"); s.showInfo(of: "Sketchpad app"); try await window(s, "one-chat-info")
    // Somebody asked you into a group, in the chat with the two of you.
    s.showsInfo = false; s.show("Mika"); try await window(s, "invitation-card")
    // An open chat from outside, with a picture reaction from the group.
    let flag = try Drawings.flag(UUID().uuidString + ".png", in: FileManager.default.temporaryDirectory)
    defer { try? FileManager.default.removeItem(at: flag.url) }
    s = await store(Sample.groups(flag: flag.url))
    await s.refreshOpenChats(kart)
    if let trailer = s.openChats[kart]?.first(where: { $0.id == "trailer" }) { s.visit(trailer, in: Sample.kartGroup) }
    try await window(s, "looking-inside")
    s.show("kart"); s.keep.drafts["kart"] = "Build 48 is out."; try await window(s, "general")
    await s.leave(group: kart); try await window(s, "group-left")

    // The sheets.
    s = await fresh(); let group = s.group(kart)!
    func newChat(_ name: String, _ height: CGFloat = 520) async throws { try await sheet(NewChatSheet(store: s, group: group), name, height) }
    try await newChat("new-chat", 420)
    s.keep.newChats[kart] = NewChat(title: "Skid marks", people: s.others(in: kart).prefix(2).map(\.id), picks: true); try await newChat("new-chat-picked")
    s.keep.newChats[kart] = NewChat(people: [s.others(in: kart)[0].id], picks: true); try await newChat("new-chat-direct")
    try await sheet(NewGroupSheet(store: s), "new-group", 520)
    s.keep.newGroup = NewGroup(title: "Climbing on Saturday", people: s.known.prefix(2).map(\.id)); try await sheet(NewGroupSheet(store: s), "new-group-picked", 520)
    s.keep.newGroup = NewGroup(); s.starting = false
    await s.refreshOpenChats(kart); try await sheet(BrowseChats(store: s, group: group), "browse", 520)
    await many.refreshOpenChats("g0"); try await sheet(BrowseChats(store: many, group: many.group("g0")!), "browse-joined", 420)
    try await shoot(BrowseChats(store: s, group: group).modifier(Themed()).dynamicTypeSize(.accessibility2), "browse-large-text", to: out, size: NSSize(width: 600, height: 620))
    try await sheet(AddPeopleSheet(store: s, adding: .init(place: kart)), "add-group", 480)
    for id in ["sound", "tracks", "Sketchpad app"] { try await sheet(AddPeopleSheet(store: s, adding: .init(place: s.isWhole(s.chat(id)!) ? s.group(of: s.chat(id)!)!.id : id)), "add-\(id)", 480) }

    // Nobody yet: the first group, just started.
    let new = await store(Sample.source(fresh: true)); try await window(new, "just-you")
    new.keep.newGroup = NewGroup(title: "Climbing"); try await sheet(NewGroupSheet(store: new), "new-group-nobody", 330)
}

/// A group's own icon: where it shows, what there is to choose, and making one from words.
@MainActor func groupIcons(to out: URL) async throws {
    let kart = "g-kart", small = NSSize(width: 760, height: 520)
    func file() throws -> URL { try ChosenPicture.cut(PretendPlayground.next()!, Crop(CGSize(width: 1024, height: 1024))) }
    let s = await store(Sample.groups())
    s.showInfo(ofGroup: kart); try await shoot(MainWindow(store: s), "group-letters", to: out)
    await s.setGroupIcon(.color("green"), of: kart); try await shoot(MainWindow(store: s), "group-color", to: out)
    await s.setGroupIcon(.picture(try file()), of: kart)
    try await shoot(MainWindow(store: s), "group-picture", to: out); try await shoot(MainWindow(store: s), "group-picture-smallest", to: out, size: small)
    try await shoot(MainWindow(store: s).dynamicTypeSize(.accessibility2), "group-picture-large-text", to: out)
    s.keep.sidebarCollapsed = true; try await shoot(MainWindow(store: s), "group-picture-collapsed", to: out); s.keep.sidebarCollapsed = false
    try await shoot(onWindow(NewChatSheet(store: s, group: s.group(kart)!)), "new-chat", to: out, size: NSSize(width: 420, height: 420))
    let alone = ChatGroup.of("Sketchpad app")
    s.show("Sketchpad app"); await s.setGroupIcon(.picture(try file()), of: alone)
    s.showInfo(ofGroup: alone); try await shoot(MainWindow(store: s), "one-chat-picture", to: out)
    s.showsInfo = false; s.show("Mika"); try await shoot(MainWindow(store: s), "invitation-card", to: out)

    for (makes, name) in [(true, ""), (false, "-no-apple-intelligence")] {
        PretendPlayground.isOn = makes
        try await shoot(IconPicker(choices: .letters(s.group("g-synth")!)) { _ in } choose: { _ in }.modifier(Themed()), "choices-group" + name, to: out, size: NSSize(width: 260, height: makes ? 236 : 196))
        try await shoot(IconPicker(choices: .drawn(current: "bird-3")) { _ in } choose: { _ in }.modifier(Themed()), "choices-yours" + name, to: out, size: NSSize(width: 344, height: 300))
    }
    try await shoot(PictureCrop(chosen: .file(try file()), shape: .group) { _ in }.modifier(Themed()), "crop-group", to: out, size: NSSize(width: 360, height: 470))
    let made = (0..<4).compactMap { _ in PretendPlayground.next().map { PictureMaker.Made(image: $0) } }, words = "a red kite over a hill"
    func maker(_ shape: IconShape, _ words: String, _ n: Int) -> some View { onWindow(PictureMaker(shape: shape, use: { _ in }, words: words, made: Array(made.prefix(n)))) }
    try await shoot(maker(.group, "", 0), "maker-start", to: out, size: NSSize(width: 420, height: 400)); try await shoot(maker(.group, words, 1), "maker-one", to: out, size: NSSize(width: 420, height: 400))
    try await shoot(maker(.group, words + " with the whole village watching from the windmill at the end of the day", 4), "maker-several", to: out, size: NSSize(width: 420, height: 480))
    try await shoot(maker(.person, words, 4), "maker-yours", to: out, size: NSSize(width: 420, height: 460))
    try await shoot(maker(.group, words, 4).dynamicTypeSize(.accessibility2), "maker-large-text", to: out, size: NSSize(width: 640, height: 560))
}

/// A sheet as high as it wants to be.
@MainActor private func onWindow(_ view: some View) -> some View {
    view.frame(maxHeight: .infinity, alignment: .top).background(Color(nsColor: .windowBackgroundColor)).modifier(Themed())
}

/// The agents of a group: picked beside people, brought by you, and not here yet. And a deleted message.
@MainActor func groupAgents(to out: URL) async throws {
    let kart = "g-kart", source = Sample.groups(); await source.own(Sample.mine)
    let s = await store(source); await s.refreshAgents()
    func window(_ name: String) async throws { try await Task.sleep(for: .milliseconds(150)); try await shoot(MainWindow(store: s), name, to: out, size: NSSize(width: 980, height: 680)) }
    func add(_ name: String, _ place: String, agents: Bool = true, _ height: CGFloat = 420) async throws { try await shoot(onWindow(AddPeopleSheet(store: s, adding: .init(place: place, agents: agents))), name, to: out, size: NSSize(width: 420, height: height)) }
    func named(_ names: String...) -> [Member.ID] { names.compactMap { n in s.others(in: kart).first { $0.name == n }?.id } }

    s.keep.newChats[kart] = NewChat(title: "Windmill", people: named("Lee", "Wren"), picks: true)
    try await shoot(onWindow(NewChatSheet(store: s, group: s.group(kart)!)), "agents-new", to: out, size: NSSize(width: 420, height: 560))
    s.keep.newChats[kart] = NewChat(title: "Windmill", people: named("Robin", "Finch"), picks: true)
    try await shoot(onWindow(NewChatSheet(store: s, group: s.group(kart)!)), "agents-new-both", to: out, size: NSSize(width: 420, height: 460))
    try await add("agents-add-unlisted", "tracks", agents: false)
    try await add("agents-bring-general", kart)
    try await add("agents-bring-unlisted", "tracks")
    try await add("agents-bring-by-itself", "Mika")
    await source.own([]); await s.refreshAgents(); try await add("agents-bring-none", kart, 260)
    await source.own(Sample.mine + ["Pip", "Finch", "Marlow", "A very long name for an agent"].map { MyAgent(id: $0, name: $0, device: "Laptop upstairs", listening: true) }); await s.refreshAgents()
    try await add("agents-bring-many", kart)
    await source.own(Sample.mine); await s.refreshAgents()

    s.show("tracks"); s.keep.drafts["tracks"] = "@w"; try await window("agents-mention"); s.keep.drafts["tracks"] = nil
    s.show("kart"); _ = await s.bring(Sample.mine[1], to: "kart"); await source.tell("Finch", listening: false); await s.load()
    try await Task.sleep(for: .milliseconds(150)); s.showsInfo = true; try await window("agents-absent")
    s.showInfo(ofGroup: kart); try await window("agents-absent-group")
    _ = await s.bring(Sample.mine[1], to: "sound"); s.showInfo(of: "sound"); try await window("agents-absent-chat"); s.show("kart")
    s.showsInfo = false; s.keep.drafts["kart"] = "@"; try await window("agents-mention-absent"); s.keep.drafts["kart"] = nil

    if let mine = s.messages["kart"]?.first(where: { $0.from?.isMe == true && $0.isTalk }) {
        try await source.say("The second one, with the bridge.", as: Sample.kartGroup.members[2], in: "kart", replyingTo: mine.id)
        try await Task.sleep(for: .milliseconds(150)); s.delete(s.messages["kart"]!.first { $0.id == mine.id }!)
        try await window("deleted"); s.reply(to: mine.id); try await window("deleted-thread")
    }
}

/// Inviting by username, being invited, and saying whether people may.
@MainActor func invitations(to out: URL) async throws {
    let source = Sample.groups(); await source.configureAccount(username: "sam", email: "sam@example.org"); await source.setInvitations(open: true)
    let s = await store(source); await s.refreshAccount()
    func window(_ name: String, _ size: NSSize = NSSize(width: 980, height: 680)) async throws { try await Task.sleep(for: .milliseconds(150)); try await shoot(MainWindow(store: s), name, to: out, size: size) }
    for (name, place) in [("invite-general", "g-kart"), ("invite-alone", "Mika")] {
        try await shoot(onWindow(AddPeopleSheet(store: s, adding: .init(place: place))), name, to: out, size: NSSize(width: 420, height: 520))
    }
    try await shoot(onWindow(NewGroupSheet(store: s)), "new-group", to: out, size: NSSize(width: 420, height: 560))
    s.show("kart")
    for asking in Sample.invitations.reversed() { await source.ask(asking) }
    await s.refreshInvitations(); try await window("asked"); try await window("asked-minimum", NSSize(width: 760, height: 520))
    s.invitationProblem = ("i1", "This invitation is over. Ask for a new one."); try await window("asked-over"); s.invitationProblem = nil
    s.keep.sidebarCollapsed = true; try await window("asked-collapsed"); s.keep.sidebarCollapsed = false
    s.invitations = []; await source.setInvitations(open: nil, asks: true); await s.refreshAccount(); s.invitations = []; try await window("note")
    let empty = SampleSource(name: "Sam", now: { Sample.now }); await empty.configureAccount(username: "sam"); await empty.ask(Sample.invitations[0])
    let new = await store(empty); await new.refreshInvitations(); try await Task.sleep(for: .milliseconds(150)); try await shoot(MainWindow(store: new), "asked-first", to: out, size: NSSize(width: 980, height: 680))
}

@MainActor func memberProfiles(to out: URL) async throws {
    let s = await store(Sample.groups())
    for id in ["Robin/", "Sam/", "Robin/Finch"] {
        let page = MemberPage(room: "kart", member: id)
        try await shoot(MemberProfile(store: s, page: page).modifier(Themed()), "profile-" + id.replacingOccurrences(of: "/", with: ""), to: out, size: NSSize(width: 420, height: 520))
    }
}
