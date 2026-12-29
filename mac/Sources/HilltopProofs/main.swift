import AppKit
import HilltopMeet
import SwiftUI

/// `HilltopProofs DIR` renders the main screens offscreen, light and dark, from made-up chats. No window is shown.
@MainActor func shoot(_ view: some View, _ name: String, to folder: URL, size: NSSize = NSSize(width: 980, height: 680), up: CGFloat = 0) async throws {
    for dark in [false, true] {
        let host = NSHostingView(rootView: view.environment(\.offscreen, true).frame(width: size.width, height: size.height).environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.displayScale, 2).environment(\.controlActiveState, .key))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        if up > 0, let list = conversation(in: host) {
            list.contentView.setBoundsOrigin(NSPoint(x: 0, y: list.contentView.bounds.minY - up))
            try await Task.sleep(for: .milliseconds(350))
        }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        window.contentView = nil
    }
}

/// The chat's own list, which an offscreen picture can scroll `up` from its end.
@MainActor private func conversation(in view: NSView) -> NSScrollView? {
    if let list = view as? NSScrollView, "\(type(of: list))" == "TalkScroll" { return list }
    return view.subviews.lazy.compactMap { conversation(in: $0) }.first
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

@MainActor private func grouping(to out: URL) async throws {
    let busy = await store(Sample.source())
    busy.showsInfo = true
    try await shoot(MainWindow(store: busy), "mac-chat-info", to: out)

    guard var chat = busy.selected else { return }
    // Keep existing Tiny Kart icons for Sam/Wren/Robin/Finch/Lee so transcript and Chat Info match,
    // and pick fresh distinct icons for Pixel and Comet.
    func existing(_ name: String) -> String { chat.members.first { $0.name == name }?.icon ?? "" }
    var taken = chat.members.compactMap(\.icon)
    func pick(_ kind: Member.Kind, _ id: String) -> String {
        let icon = IconCatalog.pick(for: kind, id: id, taken: taken)
        taken.append(icon)
        return icon
    }
    let sam = Member(seat: "s-sam", name: "Sam", icon: existing("Sam"), kind: .person, mine: true, readTo: 8)
    let wren = Member(seat: "s-sam", agent: "Wren", name: "Wren", icon: existing("Wren"), kind: .agent, owner: "Sam", mine: true, readTo: 8, deviceName: "studio")
    let pixel = Member(seat: "s-sam", agent: "Pixel", name: "Pixel", icon: pick(.agent, "Pixel"), kind: .agent, owner: "Sam", mine: true, readTo: 8)
    let robin = Member(seat: "s-robin", name: "Robin", icon: existing("Robin"), kind: .person, invitedBy: "Sam", readTo: 8, canRemove: true)
    let finch = Member(seat: "s-remote-finch", agent: "Finch", name: "Finch", icon: existing("Finch"), kind: .agent, owner: "Robin", invitedBy: "Robin", readTo: 8, canRemove: true)
    let lee = Member(seat: "s-lee", name: "Lee", icon: existing("Lee"), kind: .person, invitedBy: "Robin", readTo: 8, canRemove: true)
    let comet = Member(seat: "s-mika", agent: "Comet", name: "Comet", icon: pick(.agent, "Comet"), kind: .agent, owner: "Mika", readTo: 8, canRemove: true)

    chat.members = [sam, wren, pixel, robin, finch, lee, comet]
    let mixed = await store(SampleSource(name: "Sam", chats: [chat], messages: busy.messages))
    mixed.showsInfo = true
    try await shoot(MainWindow(store: mixed), "mac-chat-info-mixed", to: out, size: NSSize(width: 980, height: 760))
    try await shoot(MainWindow(store: mixed).environment(\.dynamicTypeSize, .accessibility3), "mac-chat-info-large-text", to: out, size: NSSize(width: 980, height: 960))

    // Far too many, in the smallest window, beside a thread.
    chat.title = "Tiny Kart track design and playtesting"
    chat.members += ["Avery Montgomery-Rodriguez", "Cleo", "Marin"].map { Member(seat: $0, name: $0, icon: pick(.person, $0), kind: .person, invitedBy: "Lee", readTo: 8, canRemove: true) }
    let full = await store(SampleSource(name: "Sam", chats: [chat], messages: busy.messages))
    try await shoot(MainWindow(store: full), "mac-header-smallest", to: out, size: NSSize(width: 760, height: 520))
    if let first = full.messages[chat.id]?.first { full.openThread(first.id) }
    try await shoot(MainWindow(store: full), "mac-header-smallest-thread", to: out, size: NSSize(width: 760, height: 520))
}

@MainActor private func devices(to out: URL) async throws {
    // 1. The Devices tab itself is with the rest of Settings, in --settings.
    let signedOut = await store(Sample.source())

    // 2. Signed in
    let signedInSource = Sample.source()
    await signedInSource.configureAccount(username: "sam", email: "sam@example.org", emailEnabled: true)
    let signedIn = await store(signedInSource)
    await signedIn.refreshDevices()
    await signedIn.refreshEmailStatus()

    // 3. Add a Device without an account: a username and password once, then a name that is taken, then Sign In
    try await shoot(AddDeviceSheet(store: signedOut, close: {}).modifier(Themed()), "devices-add-new", to: out, size: NSSize(width: 420, height: 440))
    try await shoot(AddDeviceSheet(store: signedOut, close: {}).modifier(Themed()).dynamicTypeSize(.accessibility3), "devices-add-new-large-text", to: out, size: NSSize(width: 640, height: 640))
    try await shoot(SignInSheet(store: signedOut, username: "robin", close: {}).modifier(Themed()), "devices-sign-in-filled", to: out, size: NSSize(width: 420, height: 390))

    // 4. Sign In (merge existing chats) sheet
    try await shoot(SignInSheet(store: signedOut, close: {}).modifier(Themed()), "devices-sign-in-merge", to: out, size: NSSize(width: 420, height: 390))

    // 5. Add a Device QR sheet
    let qrStore = await store(signedInSource)
    _ = await qrStore.startPairing()
    try await shoot(AddDeviceSheet(store: qrStore, close: {}).modifier(Themed()), "devices-add-qr", to: out, size: NSSize(width: 420, height: 440))

    // 6. Add a Device approval prompt
    let approveStore = await store(signedInSource)
    if let session = await approveStore.startPairing() {
        await signedInSource.simulatePairingRequest(id: session.id, name: "Sam’s iPhone", kind: "iphone")
        await approveStore.pollPairingStatus(id: session.id)
    }
    try await shoot(AddDeviceSheet(store: approveStore, close: {}).modifier(Themed()), "devices-add-approve", to: out, size: NSSize(width: 420, height: 340))

    // 7. Remove Device sheet
    let iphone = signedIn.devicesList.first { !$0.isCurrent } ?? DeviceInfo(id: "dev-iphone", name: "Sam’s iPhone", kind: "iphone")
    try await shoot(RemoveDeviceSheet(store: signedIn, device: iphone, close: {}).modifier(Themed()), "devices-remove-device", to: out, size: NSSize(width: 420, height: 380))

    // 7b. Delete Account sheet
    try await shoot(DeleteAccountSheet(store: signedIn, close: {}).modifier(Themed()), "devices-delete-account", to: out, size: NSSize(width: 420, height: 310))

    // 8. Welcome screen with "I Already Use Hilltop"
    let welcome = await store(SampleSource())
    welcome.keep.icon = "bird-3"
    try await shoot(MainWindow(store: welcome), "devices-welcome", to: out)

    // 9. Welcome screen after device removal
    welcome.removalNotice = "This device was removed from your account, and its chats were cleared."
    try await shoot(MainWindow(store: welcome), "devices-welcome-removed", to: out)

    // 10. I Already Use Hilltop menu
    welcome.removalNotice = nil
    welcome.arrivalMode = .menu
    try await shoot(MainWindow(store: welcome), "devices-already-use", to: out)

    // 11. Sign In with Password on welcome screen
    welcome.arrivalMode = .signIn
    try await shoot(MainWindow(store: welcome), "devices-welcome-signin", to: out)

    // 12. Forgot Password on welcome screen
    welcome.arrivalMode = .forgotPassword
    try await shoot(MainWindow(store: welcome), "devices-welcome-forgot", to: out)

    // 13. An invitation already used, on a new device and in the smallest window
    let usedSource = SampleSource()
    await usedSource.use(link: Sample.link)
    let used = await store(usedSource)
    await used.open(link: Sample.link)
    try await shoot(MainWindow(store: used), "devices-link-used", to: out)
    try await shoot(MainWindow(store: used), "devices-link-used-smallest", to: out, size: NSSize(width: 760, height: 520))
}

@MainActor func render() async throws {
    NSApplication.shared.setActivationPolicy(.prohibited)
    #if DEBUG
    if let i = CommandLine.arguments.firstIndex(of: "--moving") {
        try await moving(to: URL(fileURLWithPath: CommandLine.arguments[1]), only: CommandLine.arguments[(i + 1)...].filter { !$0.hasPrefix("--") }); exit(0)
    }
    #endif
    let valley = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--valley"
    let people = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--members"
    let naming = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--agents"
    let files = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--files"
    let threading = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--threads"
    let words = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--writing"
    let coming = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--replying"
    let emoji = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--reacting"
    let devs = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--devices"
    let devLink = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--device-link"
    let groupFlag = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--grouping"
    let layoutProof = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--layout"
    let marking = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--markup"
    let buttons = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--beside"
    let sizes = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--text-size"
    let project = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--talk"
    let sharing = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--share"
    let searches = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--search"
    let circles = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--groups"
    let shared = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--shared"
    let bringing = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--group-agents"
    let inviting = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--invitations"
    let asking = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--questions"
    let guests = CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--only-chat"
    guard CommandLine.arguments.count == 2 || guests || asking || inviting || circles || bringing || shared || sharing || project || searches || sizes || marking || buttons || valley || people || naming || files || threading || words || coming || emoji || devs || devLink || groupFlag || layoutProof else { print("usage: HilltopProofs DIR [--valley | --members | --grouping | --settings | --agents | --files | --markup | --threads | --writing | --replying | --reacting | --beside | --devices | --device-link | --layout | --text-size | --talk | --search | --share | --shared | --groups | --group-agents | --invitations | --only-chat]"); exit(2) }
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

    if sharing { try await renderSharing(to: out); exit(0) }
    if circles { try await groups(to: out); exit(0) }
    if inviting { try await invitations(to: out); exit(0) }
    if guests { try await onlyChat(to: out); exit(0) }
    if bringing { try await groupAgents(to: out); exit(0) }
    if shared { try await renderShared(to: out); exit(0) }
    if people { try await members(to: out); exit(0) }
    if groupFlag { try await grouping(to: out); exit(0) }
    if naming { try await agents(to: out); exit(0) }
    if marking { try await renderMarkUp(to: out); exit(0) }
    if files { try await renderFiles(to: out); exit(0) }
    if threading { try await threads(to: out); exit(0) }
    if words { try await writing(to: out); exit(0) }
    if coming { try await replying(to: out); exit(0) }
    if asking { try await questions(to: out); exit(0) }
    if emoji { try await reacting(to: out); exit(0) }
    if buttons { try await beside(to: out); exit(0) }
    if devs { try await devices(to: out); exit(0) }
    if devLink { try await deviceLink(to: out); exit(0) }
    if project { try await talk(to: out); exit(0) }
    if searches { try await search(to: out); exit(0) }
    if sizes { try await textSize(to: out); exit(0) }
    if layoutProof { try await layout(to: out); exit(0) }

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
    try await shoot(AddSheet(store: fresh, showing: .agent).environment(\.dynamicTypeSize, .accessibility3), "11-bring-an-agent-large-text", to: out, size: detail)
    let away = Sample.source(fresh: true), alone = await store(away)
    await alone.run(); try await Task.sleep(for: .milliseconds(50))
    await away.emitSampleEvent(.connection(server: "https://chat.example.org", online: false)); try await Task.sleep(for: .milliseconds(150))
    try await shoot(AddSheet(store: alone, showing: .agent), "11-bring-an-agent-offline", to: out, size: detail)
    alone.stop()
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

// This one is a whole app, because only an app has a Settings window.
if CommandLine.arguments.contains("--settings") { NSApplication.shared.setActivationPolicy(.accessory); SettingsProof.main() }
Task { @MainActor in
    do { try await render() } catch { print(error); exit(1) }
}
NSApplication.shared.run()
