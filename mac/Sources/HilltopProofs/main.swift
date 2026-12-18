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

@MainActor func render() async throws {
    NSApplication.shared.setActivationPolicy(.prohibited)
    guard CommandLine.arguments.count == 2 else { print("usage: HilltopProofs DIR"); exit(2) }
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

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
    busy.showsInfo = false; busy.keep.drafts["kart"] = nil; busy.reply(to: "k4")
    try await shoot(MainWindow(store: busy), "6-replying", to: out)
    busy.reply(to: nil)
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
