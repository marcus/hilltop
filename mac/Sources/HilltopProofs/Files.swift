import AppKit
import HilltopMeet

/// Pictures and files in the chat, in the message box and up close.
@MainActor func renderFiles(to out: URL) async throws {
    let art = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-proof-art-\(ProcessInfo.processInfo.processIdentifier)")
    try FileManager.default.createDirectory(at: art, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: art) }
    let corner = try Drawings.track("corner.png", 1600, 1000, in: art)
    let three = [try Drawings.track("wider.png", 1200, 900, in: art, bend: 0.75, radius: 0.5), try Drawings.track("sand.png", 1200, 900, in: art, grass: 0xD9B979, bend: 0.35, radius: 0.42),
                 try Drawings.track("night.png", 900, 1200, in: art, grass: 0x2F5A55, road: 0x3A434E, bend: 0.6, radius: 0.3)]
    let wide = try Drawings.track("whole-track.png", 3200, 600, in: art, bend: 0.8), tall = try Drawings.menu("menu.png", in: art)
    let white = try Drawings.sketch("sketch.png", in: art), small = try Drawings.flag("flag.png", in: art)
    let smallest = NSSize(width: 760, height: 520), usual = NSSize(width: 980, height: 680), full = NSSize(width: 1728, height: 1080)
    func shot(_ s: ChatStore, _ name: String, _ size: NSSize) async throws {
        try await Task.sleep(for: .milliseconds(200))
        try await shoot(MainWindow(store: s), name, to: out, size: size)
    }

    let sharing = await store(Sample.sharing(corner: corner, three: three))
    try await shot(sharing, "1-sharing", usual)
    try await shot(sharing, "1-sharing-tall", NSSize(width: 980, height: 1180))
    try await shot(sharing, "1-sharing-smallest", smallest)
    try await shot(sharing, "1-sharing-full", full)
    let notes = art.appendingPathComponent("drift notes.txt")
    try Data("Raise the grip to 0.7\n".utf8).write(to: notes)
    sharing.attach([.file(corner.url), .file(tall.url), .file(notes)])
    await sharing.attached()
    try await shot(sharing, "2-waiting", usual)
    sharing.keep.drafts["kart"] = "The corner from above, the menu, and what I changed."
    try await shot(sharing, "2-waiting-words", usual)
    let slow = await store(Sample.sharing(corner: corner, three: three))
    slow.attach([.file(corner.url)]); await slow.attached()
    slow.attach([.photo { try await Task.sleep(for: .seconds(3600)); throw CancellationError() }])
    slow.keep.drafts["kart"] = "The corner from above, and one that is still in iCloud."
    try await shot(slow, "2-adding", usual)
    sharing.attach(three.map { .file($0.url) } + [.file(white.url), .file(small.url)])
    await sharing.attached()
    try await shot(sharing, "2-waiting-many-smallest", smallest)
    try await shoot(MainWindow(store: sharing).environment(\.previewPointer, true), "2-dropping", to: out, size: usual)
    sharing.viewPicture(0)
    try await shot(sharing, "3-viewer", usual)
    try await shot(sharing, "3-viewer-smallest", smallest)
    try await shot(sharing, "3-viewer-full", full)

    let known = Sample.pages(corner: corner, small: small, three: three), pages = await store(known)
    try await shot(pages, "7-links", NSSize(width: 980, height: 1560))
    try await shot(pages, "7-links-smallest", smallest)
    let next = LinkPreview(url: "https://kartclub.example/kerbs", host: "kartclub.example", title: "Kerbs, and how to use them", picture: .init(id: "kerbs", width: corner.width, height: corner.height, path: corner.url.path))
    await known.know([next])
    pages.keep.drafts["kart"] = "One more: https://kartclub.example/kerbs"
    try await Task.sleep(for: .milliseconds(400))
    try await shot(pages, "7-link-waiting", usual)

    let shapes = await store(Sample.shapes(wide: wide, tall: tall, small: small, white: white, many: [corner] + three))
    try await shot(shapes, "4-shapes", NSSize(width: 980, height: 1560))
    let long = await store(Sample.tall(tall))
    try await shot(long, "5-tall", usual)
    long.viewPicture(0)
    try await shot(long, "5-tall-viewer", usual)

    let torn = art.appendingPathComponent("torn.png")
    try Data("torn".utf8).write(to: torn)
    let troubles = await store(Sample.troubles(corner: corner, other: three[0], damaged: Sample.Drawing(name: "torn.png", url: torn, width: 1200, height: 900)))
    troubles.openRow("stuckfile"); troubles.openRow("away")
    try await shot(troubles, "6-troubles", NSSize(width: 980, height: 1420))
    try await shot(troubles, "6-troubles-smallest", smallest)
}
