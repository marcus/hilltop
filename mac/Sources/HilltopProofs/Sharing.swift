import AppKit
import HilltopMeet
import SwiftUI

/// The sheet from the Share menu: a link, a picture with words, many things and chats, nothing to share it with, and trouble.
@MainActor func renderSharing(to out: URL) async throws {
    let art = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-proof-share-\(ProcessInfo.processInfo.processIdentifier)")
    try FileManager.default.createDirectory(at: art, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: art) }
    let corner = try Drawings.track("corner.png", 1600, 1000, in: art).url, night = try Drawings.track("night.png", 900, 1400, in: art, grass: 0x14201F, road: 0x232A33, bend: 0.6, radius: 0.3).url
    let notes = art.appendingPathComponent("Tuning notes for the second corner.pdf"); try Data(repeating: 0, count: 48_000).write(to: notes)
    let usual = NSSize(width: 420, height: 460)
    let usualChats = try await Sample.source().chats()
    func item(_ things: [NSItemProvider]) -> [NSExtensionItem] { let i = NSExtensionItem(); i.attachments = things; return [i] }
    func file(_ url: URL) -> NSItemProvider { NSItemProvider(object: url as NSURL) }
    func sheet(_ source: SampleSource, _ things: [NSItemProvider], hasProfile: Bool = true) async -> Sharing {
        let s = Sharing(source: source)
        await s.open(hasProfile: hasProfile); await s.take(item(things))
        return s
    }
    func shot(_ s: Sharing, _ name: String, _ size: NSSize = usual) async throws { try await shoot(ShareView(sharing: s, cancel: {}, send: {}), name, to: out, size: size) }
    let link = NSItemProvider(object: URL(string: "https://example.org/tracks/moss-hill")! as NSURL)

    try await shot(await sheet(Sample.source(), [link]), "share-link")
    let picture = await sheet(Sample.source(), [file(corner)])
    picture.pick("Mika", words: "Is this the corner you meant?")
    try await shot(picture, "share-picture")
    try await shoot(ShareView(sharing: picture, cancel: {}, send: {}).dynamicTypeSize(.accessibility3), "share-large-text", to: out, size: usual)
    let lots = (0..<4).flatMap { n in usualChats.map { var c = $0; c.id += "-\(n)"; return c } }
    var long = usualChats.first { $0.id == "kart" }!, kart = long; long.title = "Tiny Kart track design, playtesting and everything else"
    try await shot(await sheet(SampleSource(name: "Sam", chats: [long] + lots), [file(corner), file(night), file(notes), link]), "share-much")
    try await shot(await sheet(SampleSource(name: "Sam", chats: [kart]), [NSItemProvider(object: "The second corner needs a wider kerb." as NSString)]), "share-words-one-chat")
    try await shot(await sheet(SampleSource(), [link]), "share-nowhere")
    let broken = await sheet(Sample.source(), [file(art.appendingPathComponent("gone.png"))])
    try await Task.sleep(for: .milliseconds(300))
    try await shot(broken, "share-trouble")
}
