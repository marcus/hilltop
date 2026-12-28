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
    s.keep.newChats[kart] = NewChat(title: "Skid marks", people: s.people(in: kart).prefix(2).map(\.id)); try await sheet(NewChatSheet(store: s, place: kart), "new-people", 390)
    s.keep.newChats[kart]?.chosen = true; try await sheet(NewChatSheet(store: s, place: kart), "new-people-open", 390)
    s.keep.newChats[kart] = NewChat(people: [s.people(in: kart)[0].id]); try await sheet(NewChatSheet(store: s, place: kart), "new-direct", 390)
    try await sheet(NewChatSheet(store: s, place: "Mika"), "add-a-chat", 330)
    await s.refreshOpenChats(kart); try await sheet(BrowseChats(store: s, group: kart), "browse", 420)
    for id in ["sound", "tracks", "kart"] {
        s.show(id); try await Task.sleep(for: .milliseconds(100))
        try await shoot(AddPopover(store: s, chat: s.selected!, showing: .both).frame(maxHeight: .infinity, alignment: .top).background(Color(nsColor: .windowBackgroundColor)).modifier(Themed()), "invite-\(id)", to: out, size: NSSize(width: 288, height: 480))
    }
}
