import AppKit
import HilltopMeet
import SwiftUI

/// `HilltopProofs DIR --beside`: the buttons that show with a pointer, at the end of every kind of message.
@MainActor func beside(to out: URL) async throws {
    let art = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-proof-beside-\(ProcessInfo.processInfo.processIdentifier)")
    try FileManager.default.createDirectory(at: art, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: art) }
    let small = NSSize(width: 760, height: 520), usual = NSSize(width: 980, height: 680)
    let source = Sample.source(), s = await store(source)
    guard let room = s.selected?.members else { return }
    func member(_ name: String) -> Member { room.first { $0.name == name }! }
    func shoot(_ name: String, _ size: NSSize, text: DynamicTypeSize = .large, up: CGFloat = 0) async throws {
        await s.load()
        try await HilltopProofs.shoot(MainWindow(store: s).dynamicTypeSize(text).environment(\.previewControls, "*"), name, to: out, size: size, up: up)
    }
    // Last lines of every length, from one person and then another.
    let words = "Build 49 holds the inner curb on every lap we replayed last night with the new grip".split(separator: " ")
    for n in 9...16 { try await source.say(words.prefix(n).joined(separator: " ") + ".", as: member(n < 13 ? "Robin" : "Lee"), in: "kart") }
    try await shoot("lines", usual)
    try await shoot("lines-minimum", small)
    try await shoot("lines-large-text", usual, text: .accessibility2)
    try await source.say("Run it:\n```\nkart --track windmill --laps 200 --grip 0.7 --replay last-corner --compare build-48\n```", as: member("Finch"), in: "kart")
    try await source.say("| Idea | Clean laps | What it costs us before Friday |\n|---|---|---|\n| Slow the kart down | 91% | The long straight feels dull |\n| Raise the grip | 94% | New skid marks |", as: member("Juniper"), in: "kart")
    try await source.say("> The kart slides wide on the last corner. Can we fix that before Friday’s build, all of us?", as: member("Wren"), in: "kart")
    try await source.say("1. Raise the grip.\n2. Draw the skid marks for the wide corner, and the old one behind a ghost gate too.", as: member("Wren"), in: "kart")
    try await shoot("kinds", usual)
    let tall = (1...14).map { "Lap \($0) was clean, and the kart kept to the inner curb through the last corner even when two of them entered it side by side." }.joined(separator: "\n\n")
    try await source.say(tall, as: member("Finch"), in: "kart")
    try await shoot("tall", usual)
    try await shoot("tall-further-up", usual, up: 150)
    try await shoot("tall-minimum", small, up: 300)
    s.openThread("k1")
    for n in [4, 6, 7, 8, 9] { try await source.say(words.prefix(n).joined(separator: " ") + ".", as: member("Lee"), in: "kart", replyingTo: "k1") }
    try await shoot("thread", usual)
    try await shoot("thread-minimum", small)
    // Words, then files that aren't pictures: taller than the window together, and either alone isn't.
    let files = try ["laps-build-48.csv", "laps-build-49.csv", "kart-wheels.blend", "windmill.blend", "tuning.toml"].map {
        try JSONDecoder().decode(Attachment.self, from: Data(#"{"id":"\#($0)","name":"\#($0)","size":48000}"#.utf8))
    }
    var long = s.messages["kart"]!.last!; long.id = "long"; long.at += 60_000; long.files = files
    long.text = (1...5).map { "Lap \($0) was clean, and the kart kept to the inner curb through the last corner even when two of them entered it side by side." }.joined(separator: "\n\n")
    let sending = await store(SampleSource(name: "Sam", chats: [s.selected!], messages: ["kart": s.messages["kart"]! + [long]], now: { Sample.now }))
    for up in [CGFloat(260), 330] { try await HilltopProofs.shoot(MainWindow(store: sending).environment(\.previewControls, "*"), "files-\(Int(up))", to: out, size: small, up: up) }
    let pictures = await store(Sample.sharing(corner: try Drawings.track("corner.png", 1600, 1000, in: art), three: []))
    for (name, size) in [("picture", usual), ("picture-minimum", small)] {
        try await Task.sleep(for: .milliseconds(200))
        try await HilltopProofs.shoot(MainWindow(store: pictures).environment(\.previewControls, "*"), name, to: out, size: size)
    }
}
