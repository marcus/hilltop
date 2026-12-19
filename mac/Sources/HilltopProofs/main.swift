import AppKit
import HilltopMeet
import SwiftUI

/// `HilltopProofs DIR` renders the main screens offscreen, light and dark, from made-up chats. No window is shown.
@MainActor func shoot(_ view: some View, _ name: String, to folder: URL, size: NSSize = NSSize(width: 980, height: 680)) async throws {
    for dark in [false, true] {
        let host = NSHostingView(rootView: view.environment(\.offscreen, true).frame(width: size.width, height: size.height).environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.displayScale, 2).environment(\.controlActiveState, .key))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        window.contentView = nil
    }
}

@MainActor func store(_ source: SampleSource) async -> ChatStore {
    let s = ChatStore(source: source)
    s.now = { Sample.now }
    await s.load()
    return s
}

@MainActor private func members(to out: URL) async throws {
    let busy = await store(Sample.source())
    guard var chat = busy.selected else { return }
    for member in chat.members.prefix(2) {
        try await shoot(MainWindow(store: busy).environment(\.previewMember, member.id), "tooltip-" + member.kind.rawValue, to: out)
    }
    _ = await busy.makeLink(sharingEverything: false)
    busy.showsInfo = true
    try await shoot(MainWindow(store: busy), "chat-info-6", to: out)

    var pair = chat
    pair.members = chat.members.filter { $0.mine == true }
    pair.last = nil
    let two = await store(SampleSource(name: "Sam", chats: [pair]))
    two.showsInfo = true
    try await shoot(MainWindow(store: two), "chat-info-2", to: out)

    chat.title = "Tiny Kart track design and playtesting"
    chat.members.append(Member(seat: "a", name: "Avery Montgomery-Rodriguez", kind: .person, invitedBy: "Robin", canRemove: true))
    chat.members.append(Member(seat: "a", agent: "Foxglove", name: "Foxglove", kind: .agent, owner: "Avery Montgomery-Rodriguez"))
    for name in ["Cleo", "Marin", "Noor", "Tove"] {
        chat.members.append(Member(seat: name, name: name, kind: .person, invitedBy: "Lee", canRemove: true))
    }
    let dozen = await store(SampleSource(name: "Sam", chats: [chat], messages: busy.messages))
    try await shoot(MainWindow(store: dozen).environment(\.previewMember, chat.members[7].id), "tooltip-long", to: out)
    dozen.showsInfo = true
    try await shoot(MainWindow(store: dozen), "chat-info-12", to: out)
    try await shoot(MainWindow(store: dozen), "chat-info-12-tall", to: out, size: NSSize(width: 1024, height: 1070))
}

@MainActor private func preferences(to out: URL) async throws {
    let store = await store(Sample.source())
    store.permission = .on; store.update = .current
    let size = NSSize(width: 480, height: 460)
    for choice in Appearance.allCases {
        store.keep.appearance = choice
        try await shoot(SettingsView(store: store, version: "0.9.0"), "settings-" + choice.rawValue, to: out, size: size)
    }
    store.keep.appearance = .auto; store.permission = .unasked; store.update = .ready("0.9.1")
    try await shoot(SettingsView(store: store, version: "0.9.0"), "settings-update-ready", to: out, size: size)
    store.draftMyName("Sam @ Tiny Kart"); await store.useMyName()
    try await shoot(SettingsView(store: store, version: "0.9.0"), "settings-name-refused", to: out, size: size)
    store.draftMyName("Maximiliana Alexandrina Montgomery-Rodriguez of Tiny Kart Cup"); await store.useMyName()
    try await shoot(SettingsView(store: store, version: "0.9.0"), "settings-name-long", to: out, size: size)
    store.draftMyName("Sam"); await store.useMyName()
    store.permission = .off; store.update = .misplaced
    try await shoot(SettingsView(store: store, version: "0.9.0"), "settings-misplaced", to: out, size: size)
}

@MainActor func render() async throws {
    NSApplication.shared.setActivationPolicy(.prohibited)
    let valley = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--valley"
    let people = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--members"
    let settings = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--settings"
    let pausing = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--paused"
    let files = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--files"
    let threading = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--threads"
    let words = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--writing"
    guard CommandLine.arguments.count == 2 || valley || people || settings || pausing || files || threading || words else { print("usage: HilltopProofs DIR [--valley | --members | --settings | --paused | --files | --threads | --writing]"); exit(2) }
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

    if people { try await members(to: out); exit(0) }
    if settings { try await preferences(to: out); exit(0) }
    if pausing { try await paused(to: out); exit(0) }
    if files { try await renderFiles(to: out); exit(0) }
    if threading { try await threads(to: out); exit(0) }
    if words { try await writing(to: out); exit(0) }

    let first = await store(SampleSource())
    first.keep.icon = "bird-3"
    try await shoot(MainWindow(store: first), "1-first-launch", to: out)
    let guest = SampleSource()
    await guest.offer(Sample.invitation, link: Sample.link)
    let joining = await store(guest)
    joining.keep.name = "Sam"
    joining.keep.icon = "bird-3"
    await joining.open(link: Sample.link)
    try await shoot(MainWindow(store: joining), "2-join", to: out)
    let fresh = await store(Sample.source(fresh: true))
    if valley {
        fresh.beginStarting()
        try await shoot(MainWindow(store: fresh), "13-new-chat", to: out)
        for (label, size) in [("wide", NSSize(width: 1600, height: 600)),
                              ("narrow", NSSize(width: 760, height: 920)),
                              ("minimum", NSSize(width: 760, height: 520)),
                              ("fullscreen", NSSize(width: 1728, height: 1117))] {
            try await shoot(MainWindow(store: first), "1-first-launch-" + label, to: out, size: size)
            try await shoot(MainWindow(store: joining), "2-join-" + label, to: out, size: size)
            try await shoot(MainWindow(store: fresh), "13-new-chat-" + label, to: out, size: size)
        }
        exit(0)
    }
    try await shoot(MainWindow(store: fresh), "3-just-you", to: out)
    let detail = NSSize(width: 420, height: 260)
    try await shoot(AddSheet(store: fresh, showing: .agent), "11-bring-an-agent", to: out, size: detail)
    try await shoot(AddSheet(store: fresh, showing: .invite), "12-invite-someone", to: out, size: detail)
    fresh.beginStarting()
    try await shoot(MainWindow(store: fresh), "13-new-chat", to: out)
    let busy = await store(Sample.source())
    busy.keep.drafts["kart"] = "I can draw the skid marks tonight."
    try await shoot(MainWindow(store: busy), "4-busy-chat", to: out)
    busy.update = .ready("0.8.1")
    try await shoot(MainWindow(store: busy), "10-update-ready", to: out)
    busy.update = .idle
    _ = await busy.makeLink(sharingEverything: false)
    busy.showsInfo = true
    try await shoot(MainWindow(store: busy), "5-chat-info", to: out)
    busy.showsInfo = false; busy.keep.drafts["kart"] = nil; busy.reply(to: "k1")
    try await shoot(MainWindow(store: busy), "6-thread", to: out)
    busy.closeThread()
    try await shoot(AddSheet(store: busy), "9-invite-and-bring", to: out)
    await busy.leave()
    try await shoot(MainWindow(store: busy), "7-left", to: out)
    try await shoot(IconSheet(), "8-icons", to: out)
    exit(0)
}

Task { @MainActor in
    do { try await render() } catch { print(error); exit(1) }
}
NSApplication.shared.run()
