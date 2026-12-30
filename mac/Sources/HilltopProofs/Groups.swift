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
    func sheet(_ view: some View, _ name: String, _ height: CGFloat) async throws { try await shoot(view.modifier(Themed()), name, to: out, size: NSSize(width: 420, height: height)) }

    // The list.
    var s = await fresh()
    try await window(s, "list"); try await window(s, "list-minimum", small)
    try await shoot(MainWindow(store: s).environment(\.previewPointer, true), "list-pointer", to: out)
    try await shoot(MainWindow(store: s).dynamicTypeSize(.accessibility2), "list-large-text", to: out)
    s.keep.folded = [kart]; s.show("presets"); try await window(s, "list-folded")
    s.keep.folded = []; s.keep.sidebarCollapsed = true; s.show("tracks"); try await window(s, "list-collapsed")
    try await shoot(GroupTileChats(store: s, group: Sample.kartGroup) {} askToLeave: {}.modifier(Themed()), "list-collapsed-chats", to: out, size: NSSize(width: 240, height: 250))
    s.keep.sidebarCollapsed = false; s.setPinned("sound", true); s.setPinned("Mika", true); try await window(s, "list-pinned")
    s.search = "robin"; try await window(s, "search")
    let many = await store(Sample.manyGroups())
    try await window(many, "many", tall)
    many.keep.folded = Set(many.groups.map(\.id)); try await window(many, "many-folded")

    // Chat Info and the group's page.
    s = await fresh()
    s.showsInfo = true; try await window(s, "info-general")
    s.showInfo(ofGroup: kart); _ = await s.makeLink(sharingEverything: false, in: kart); try await window(s, "group-page"); try await window(s, "group-page-minimum", small)
    s.showInfo(of: "tracks"); try await window(s, "info-unlisted")
    s.showInfo(of: "robin"); try await window(s, "info-direct")
    s.showInfo(of: "Mika"); try await window(s, "info-by-itself")
    // An open chat from outside.
    s.showsInfo = false; await s.refreshOpenChats(kart)
    if let trailer = s.openChats[kart]?.first(where: { $0.id == "trailer" }) { s.visit(trailer, in: Sample.kartGroup) }
    try await window(s, "looking-inside")
    s.show("kart"); s.keep.drafts["kart"] = "Build 48 is out."; try await window(s, "general")
    await s.leave(group: kart); try await window(s, "group-left")

    // The sheets.
    s = await fresh()
    try await sheet(NewChatSheet(store: s, place: kart), "new", 390)
    s.keep.newChats[kart] = NewChat(title: "Skid marks", people: s.others(in: kart).prefix(2).map(\.id)); try await sheet(NewChatSheet(store: s, place: kart), "new-people", 390)
    s.keep.newChats[kart]?.chosen = true; try await sheet(NewChatSheet(store: s, place: kart), "new-people-open", 390)
    s.keep.newChats[kart] = NewChat(people: [s.others(in: kart)[0].id]); try await sheet(NewChatSheet(store: s, place: kart), "new-direct", 390)
    try await sheet(NewChatSheet(store: s, place: "Mika"), "add-a-chat", 330)
    await s.refreshOpenChats(kart); try await sheet(BrowseChats(store: s, group: kart), "browse", 420)
    await many.refreshOpenChats("g0"); try await sheet(BrowseChats(store: many, group: "g0"), "browse-joined", 420)
    let bare = await store(Sample.groups(onlyGeneral: true)); await bare.refreshOpenChats(kart)
    try await sheet(BrowseChats(store: bare, group: kart), "browse-empty", 420)
    try await shoot(BrowseChats(store: bare, group: kart).modifier(Themed()).dynamicTypeSize(.accessibility2), "browse-empty-large-text", to: out, size: NSSize(width: 600, height: 420))
    for id in ["sound", "tracks", "kart"] {
        s.show(id); try await Task.sleep(for: .milliseconds(100))
        try await shoot(AddPopover(store: s, chat: s.selected!, showing: .both).frame(maxHeight: .infinity, alignment: .top).background(Color(nsColor: .windowBackgroundColor)).modifier(Themed()), "invite-\(id)", to: out, size: NSSize(width: 288, height: 480))
    }

}

/// The agents of a group: picked beside people, brought by you, and not here yet. And a deleted message.
@MainActor func groupAgents(to out: URL) async throws {
    let kart = "g-kart", source = Sample.groups(); await source.own(Sample.mine)
    let s = await store(source); await s.refreshAgents()
    func window(_ name: String) async throws { try await Task.sleep(for: .milliseconds(150)); try await shoot(MainWindow(store: s), name, to: out, size: NSSize(width: 980, height: 680)) }
    func popover(_ name: String, _ chat: Chat.ID, _ showing: ChatStore.AddPopover, _ height: CGFloat) async throws {
        s.show(chat); try await Task.sleep(for: .milliseconds(150))
        try await shoot(AddPopover(store: s, chat: s.selected!, showing: showing).frame(maxHeight: .infinity, alignment: .top).background(Color(nsColor: .windowBackgroundColor)).modifier(Themed()), name, to: out, size: NSSize(width: 288, height: height))
    }
    func named(_ names: String...) -> [Member.ID] { names.compactMap { n in s.others(in: kart).first { $0.name == n }?.id } }

    s.keep.newChats[kart] = NewChat(title: "Windmill", people: named("Lee", "Wren"))
    try await shoot(NewChatSheet(store: s, place: kart).modifier(Themed()), "agents-new", to: out, size: NSSize(width: 420, height: 460))
    s.keep.newChats[kart] = NewChat(title: "Windmill", people: named("Robin", "Finch"))
    try await shoot(NewChatSheet(store: s, place: kart).modifier(Themed()), "agents-new-both", to: out, size: NSSize(width: 420, height: 460))
    try await popover("agents-add-unlisted", "tracks", .both, 460)
    try await popover("agents-bring-general", "kart", .agent, 320)
    try await popover("agents-bring-unlisted", "tracks", .agent, 320)
    try await popover("agents-bring-by-itself", "Mika", .agent, 320)
    await source.own([]); await s.refreshAgents(); try await popover("agents-bring-none", "kart", .agent, 200)
    await source.own(Sample.mine + ["Pip", "Finch", "Marlow", "A very long name for an agent"].map { MyAgent(id: $0, name: $0, device: "Laptop upstairs", listening: true) }); await s.refreshAgents()
    try await popover("agents-bring-many", "kart", .agent, 420)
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
    for (name, chat, showing) in [("invite-general", "kart", ChatStore.AddPopover.both), ("invite-alone", "Mika", .invite)] {
        s.show(chat); try await Task.sleep(for: .milliseconds(150))
        try await shoot(AddPopover(store: s, chat: s.selected!, showing: showing).frame(maxHeight: .infinity, alignment: .top).background(Color(nsColor: .windowBackgroundColor)).modifier(Themed()), name, to: out, size: NSSize(width: 288, height: 340))
    }
    s.show("kart")
    for asking in Sample.invitations.reversed() { await source.ask(asking) }
    await s.refreshInvitations(); try await window("asked"); try await window("asked-minimum", NSSize(width: 760, height: 520))
    s.invitationProblem = ("i1", "This invitation is over. Ask for a new one."); try await window("asked-over"); s.invitationProblem = nil
    s.keep.sidebarCollapsed = true; try await window("asked-collapsed"); s.keep.sidebarCollapsed = false
    s.invitations = []; await source.setInvitations(open: nil, asks: true); await s.refreshAccount(); s.invitations = []; try await window("note")
    let empty = SampleSource(name: "Sam", now: { Sample.now }); await empty.configureAccount(username: "sam"); await empty.ask(Sample.invitations[0])
    let new = await store(empty); await new.refreshInvitations(); try await Task.sleep(for: .milliseconds(150)); try await shoot(MainWindow(store: new), "asked-first", to: out, size: NSSize(width: 980, height: 680))
}
