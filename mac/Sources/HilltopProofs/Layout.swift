import AppKit
import HilltopMeet
import SwiftUI

/// `HilltopProofs DIR --layout`: full-width messages and collapsible icon-only Mac sidebar.
@MainActor func layout(to out: URL) async throws {
    let art = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-layout-art-\(ProcessInfo.processInfo.processIdentifier)")
    try FileManager.default.createDirectory(at: art, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: art) }
    let corner = try Drawings.track("corner.png", 1600, 1000, in: art)

    let wide = NSSize(width: 1440, height: 900)
    let narrow = NSSize(width: 820, height: 640)

    // Rich wide conversation with pinned + unpinned chats, unread chats, a dimmed/left chat,
    // a long full-width paragraph, a code block, a picture (stays capped at 600pt), and a replying indicator.
    let source = Sample.source()
    _ = try await source.pin("kart", true)
    _ = try await source.pin("Mika", true)
    let s = await store(source)
    // Add a long paragraph so full-width text wrapping is unmistakably visible at 1440pt.
    if let finch = s.selected?.members.first(where: { $0.name == "Finch" }),
       let robin = s.selected?.members.first(where: { $0.name == "Robin" }) {
        try await source.say(
            "On wide displays the replay notes read much better without an artificial right margin: lap 142 hit 27.9 m/s through the apex with zero countersteer correction, and every test run held the inner curb cleanly even when two karts entered side by side from the back straight.",
            as: finch, in: "kart"
        )
        try await source.say("Here’s the corner map for Friday’s playtest.", as: robin, in: "kart")
        try await source.expect(replyFrom: robin, in: "kart")
    }
    // A single icon fills the corner where the unread dot goes.
    if let one = s.chats.first(where: { $0.title == "Sprite sheets" }) { _ = try await source.markUnread(one.id) }
    // Leave one chat to verify 0.55 dimmed styling in collapsed rail too.
    _ = try? await source.leave("Synth plugin")
    await s.load()
    s.selection = "kart"
    s.keep.drafts["kart"] = "Looks great, let’s ship build 49 after lunch."
    try await Task.sleep(for: .milliseconds(150))

    // 1. Wide (1440x900) expanded sidebar, Light and Dark
    s.keep.sidebarCollapsed = false
    try await shoot(MainWindow(store: s), "1-wide-expanded", to: out, size: wide)

    // 2. Wide (1440x900) collapsed icon-only sidebar, Light and Dark
    s.keep.sidebarCollapsed = true
    try await shoot(MainWindow(store: s), "2-wide-collapsed", to: out, size: wide)

    // 3. Narrow (820x640) collapsed sidebar with Thread open, Light and Dark
    s.reply(to: "k1")
    try await Task.sleep(for: .milliseconds(150))
    try await shoot(MainWindow(store: s), "3-narrow-collapsed-thread", to: out, size: narrow)

    // 4. Narrow (820x640) collapsed sidebar with Chat Info open, Light and Dark
    s.closeThread()
    _ = await s.makeLink(sharingEverything: false)
    s.showsInfo = true
    try await Task.sleep(for: .milliseconds(150))
    try await shoot(MainWindow(store: s), "4-narrow-collapsed-info", to: out, size: narrow)

    // 5. Collapsed sidebar edge states: offline and update ready, Light and Dark
    s.showsInfo = false
    s.update = .ready("0.15.8")
    await s.run()
    defer { s.stop() }
    try await Task.sleep(for: .milliseconds(50))
    await source.emitSampleEvent(.connection(server: "https://chat.example.org", online: false))
    try await Task.sleep(for: .milliseconds(150))
    try await shoot(MainWindow(store: s), "5-collapsed-offline-update", to: out, size: narrow)

    // 6. Wide (1440x900) with picture mosaic capped at 600pt alongside full-width text, Light and Dark
    let picSource = Sample.sharing(corner: corner, three: [])
    _ = try await picSource.pin("kart", true)
    let pics = await store(picSource)
    pics.keep.sidebarCollapsed = true
    try await Task.sleep(for: .milliseconds(250))
    try await shoot(MainWindow(store: pics), "6-wide-collapsed-picture", to: out, size: wide)
}
