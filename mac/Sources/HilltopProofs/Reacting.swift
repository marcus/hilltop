import AppKit
@testable import HilltopMeet
import SwiftUI

/// `HilltopProofs DIR --reacting`: emoji on messages, in the chat and in a thread, and the ways to put one there.
@MainActor func reacting(to out: URL) async throws {
    let small = NSSize(width: 760, height: 520), source = Sample.source(), s = await store(source)
    guard let room = s.selected?.members else { return }
    func react(_ emoji: String, _ message: String, _ names: String..., pending: Bool = false) async throws {
        for name in names { try await source.react(emoji, to: message, in: "kart", as: room.first { $0.name == name }!, pending: pending) }
    }
    func shoot(_ name: String, _ size: NSSize = NSSize(width: 980, height: 680), text: DynamicTypeSize = .large, over: Message.ID? = nil) async throws {
        await s.load()
        try await HilltopProofs.shoot(MainWindow(store: s).dynamicTypeSize(text).environment(\.previewControls, over), name, to: out, size: size)
    }
    try await react("👍", "k5", "Robin")
    try await shoot("one")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let corner = try Drawings.track("corner.png", 1200, 800, in: folder)
    let sourceWithArt = Sample.sharing(corner: corner, three: [corner])
    let gallery = await store(sourceWithArt)
    if let m = gallery.messages["kart"]?.first, let file = m.files?.first {
        let draft = ReactionDraft(message: m, file: file, thread: nil)
        try await HilltopProofs.shoot(PictureCrop(store: gallery, draft: draft).modifier(Themed()), "make-reaction", to: out, size: NSSize(width: 336, height: 504))
    }
    for name in ["Flying", "Tight corner", "New route", "Build landed"] {
        let url = name == "Tight corner" ? corner.url : try ChosenPicture.cut(PretendPlayground.next()!, Crop(CGSize(width: 1024, height: 1024)))
        _ = try await source.react(name, to: "k5", in: "kart", remove: false, picture: url)
        if url != corner.url { try? FileManager.default.removeItem(at: url) }
    }
    try await react("Flying", "k5", "Robin", "Lee")
    try await shoot("group-reactions")
    try await shoot("group-reactions-minimum", small)
    try await shoot("group-reactions-large", NSSize(width: 1728, height: 1117), text: .accessibility5)
    try await HilltopProofs.shoot(QuickReactions(art: s.selected?.art ?? []) { _, _ in }.background(Color(nsColor: .windowBackgroundColor)).modifier(Themed()), "group-picker", to: out, size: NSSize(width: 244, height: 112))
    try await react("👍", "k4", "Robin", "Sam", "Lee"); try await react("🎉", "k4", "Juniper"); try await react("👀", "k4", "Sam"); try await react("❤️", "k4", "Lee", "Wren")
    try await react("👍", "k1", "Lee", "Finch"); try await react("😂", "k7", "Sam"); try await react("👀", "k7", "Robin", "Juniper")
    try await shoot("several")
    try await shoot("several-minimum", small)
    try await shoot("several-full-screen", NSSize(width: 1728, height: 1117))
    try await shoot("several-large-text", text: .accessibility2)
    try await shoot("several-largest-text", NSSize(width: 1728, height: 1117), text: .accessibility5)
    try await shoot("pointer", over: "k4")
    try await shoot("pointer-over-code", NSSize(width: 980, height: 1000), over: "k2")
    try await HilltopProofs.shoot(QuickReactions { _, _ in }.background(Color(nsColor: .windowBackgroundColor)).modifier(Themed()), "quick-row", to: out, size: NSSize(width: 244, height: 52))
    s.openThread("k1")
    try await shoot("thread")
    try await shoot("thread-minimum", small, over: "k7")
    s.closeThread()
    // Without a connection. The last one is being taken off, and Robin's stays.
    try await react("👍", "k6", "Robin"); try await react("🎉", "k6", "Sam", pending: true)
    try await shoot("waiting")
    for emoji in ["👍", "❤️", "😂", "👀", "🎉", "🏁", "🛞", "🔥", "🚀", "🙌", "👏", "🤔", "😮", "💯", "✅", "🎯", "🌵", "🏎️", "🛠️", "🎨", "🧪", "☕️", "🐦", "👩‍💻", "👋🏽", "🇳🇱", "1️⃣"] {
        try await react(emoji, "k5", "Finch", "Lee")
    }
    try await react("🏁", "k5", "Sam", "Robin")
    try await shoot("many")
    try await shoot("many-minimum", small)
    await s.leave()
    try await shoot("ended")
}
