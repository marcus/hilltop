import AppKit
import HilltopMeet
import SwiftUI

/// `HilltopProofs DIR --search`: what the Search field finds.
@MainActor func search(to out: URL) async throws {
    let small = NSSize(width: 760, height: 520)
    let art = FileManager.default.temporaryDirectory.appendingPathComponent("Hilltop search art")
    try? FileManager.default.createDirectory(at: art, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: art) }
    let source = Sample.sharing(corner: try Drawings.track("corner.png", 1600, 1000, in: art), three: [])
    let s = await store(source), kart = s.selected!
    let first = s.messages["kart"]!.first!
    try await source.say("The corner needs **more grip**, not less speed. See [the laps](https://example.org/laps).", as: kart.members.first { $0.name == "Finch" }!, in: "kart", replyingTo: first.id)
    await s.load()
    func look(_ words: String, _ name: String, size: NSSize = NSSize(width: 980, height: 680)) async throws {
        s.search = words
        try await Task.sleep(for: .milliseconds(400))
        try await shoot(MainWindow(store: s), name, to: out, size: size)
    }
    try await look("the", "many")
    try await look("the", "many-minimum", size: small)
    try await look("corner", "messages")
    try await look("rob", "person")
    try await look("laps.csv", "file")
    try await look("windmill", "nothing")
    s.keep.textStep = 5
    try await look("the", "many-large-text")
    s.keep.textStep = 0
    await source.stopSearch("Search isn’t available right now. This device may be full.")
    try await look("tiny", "unavailable")
}
