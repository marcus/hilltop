import AppKit
import HilltopMeet
import SwiftUI

/// `HilltopProofs DIR --threads`: threads in the chat and beside it, in the states that could crowd either.
@MainActor func threads(to out: URL) async throws {
    let small = NSSize(width: 760, height: 520), full = NSSize(width: 1728, height: 1117)
    let source = Sample.source(), s = await store(source)
    guard let room = s.selected?.members else { return }
    func member(_ name: String) -> Member { room.first { $0.name == name }! }
    func shoot(_ name: String, _ size: NSSize = NSSize(width: 980, height: 680)) async throws {
        try await Task.sleep(for: .milliseconds(100))
        try await HilltopProofs.shoot(MainWindow(store: s), name, to: out, size: size)
    }
    try await shoot("chat")
    s.showsInfo = true
    try await shoot("seen-by-minimum", small)

    // One that has answers, and one that is about to get its first.
    s.reply(to: "k1")
    try await shoot("thread")
    s.keep.drafts["kart/k1"] = "Both, then. I’ll draw skid marks for the wide one and leave the old corner behind a ghost gate, so we can switch between them on Friday."
    s.keep.alsoToChat = ["kart/k1"]
    try await shoot("thread-writing")
    try await shoot("thread-writing-minimum", small)
    try await shoot("thread-fullscreen", full)
    s.keep.drafts["kart/k1"] = nil; s.keep.alsoToChat = []
    s.reply(to: "k2")
    try await shoot("thread-new")
    s.closeThread()

    // Answers arrive while you're in the chat.
    try await source.say("The tuning is in. Drift grip is 0.7 and the top speed stays at 28.", as: member("Wren"), in: "kart", replyingTo: "k6")
    try await source.say("I’ll have the corner by ten.", as: member("Lee"), in: "kart", replyingTo: "k1")
    try await source.say("Two versions of it, so we can compare.", as: member("Lee"), in: "kart", replyingTo: "k1")
    await s.load()
    try await shoot("new-replies")
    try await shoot("new-replies-minimum", small)
    s.reply(to: "k1")
    try await shoot("thread-new-replies")
    s.closeThread()

    // A reply that also went to the chat, and a long thread with code in it.
    try await source.say("The wide corner is in build 49. Please try it.", as: member("Lee"), in: "kart", replyingTo: "k1", alsoToChat: true)
    for i in 0..<14 {
        try await source.say(i == 9 ? "This one passes:\n```\ncorner = { \"radius\": 11.0, \"camber\": 4 }\n```\nAnd it *keeps* the shortcut." : ["Lap \(i + 1) was clean.", "I missed the gate on lap \(i + 1), but only just. The camera turned a moment too late."][i % 2],
                             as: member(["Finch", "Juniper", "Robin"][i % 3]), in: "kart", replyingTo: "k1")
    }
    await s.load()
    try await shoot("also-in-chat")
    s.reply(to: "k1")
    try await shoot("thread-long")
    await s.leave()
    try await shoot("thread-ended")
    try await shoot("thread-ended-minimum", small)
    try await threadsWithFiles(to: out)
    try await crowdedThread(to: out)
}

@MainActor private func threadsWithFiles(to out: URL) async throws {
    let art = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-proof-threads-\(ProcessInfo.processInfo.processIdentifier)")
    try FileManager.default.createDirectory(at: art, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: art) }
    let corner = try Drawings.track("corner.png", 1600, 1000, in: art)
    let three = [try Drawings.track("wider.png", 1200, 900, in: art, bend: 0.75, radius: 0.5), try Drawings.track("sand.png", 1200, 900, in: art, grass: 0xD9B979, bend: 0.35, radius: 0.42),
                 try Drawings.track("night.png", 900, 1200, in: art, grass: 0x2F5A55, road: 0x3A434E, bend: 0.6, radius: 0.3)]
    let s = await store(await Sample.sharingInAThread(corner: corner, three: three)), small = NSSize(width: 760, height: 520)
    func shoot(_ name: String, _ size: NSSize = NSSize(width: 980, height: 680)) async throws {
        try await Task.sleep(for: .milliseconds(200))
        try await HilltopProofs.shoot(MainWindow(store: s), name, to: out, size: size)
    }
    try await shoot("reply-not-sent")
    s.reply(to: "p1")
    try await shoot("thread-files", NSSize(width: 980, height: 1100))
    s.attach([.file(three[0].url), .file(three[2].url)], in: "p1")
    await s.attached()
    s.keep.drafts["kart/p1"] = "These two, side by side?"
    try await shoot("thread-files-waiting")
    try await shoot("thread-files-waiting-minimum", small)
    // Each lights up by itself. Both are lit here to see where they end.
    try await HilltopProofs.shoot(MainWindow(store: s).environment(\.previewPointer, true), "thread-dropping", to: out)
}

/// A dozen members, one with a very long name.
@MainActor private func crowdedThread(to out: URL) async throws {
    let sample = await store(Sample.source())
    guard var chat = sample.selected else { return }
    let avery = Member(seat: "a", name: "Avery Montgomery-Rodriguez from the Tiny Kart playtest group", kind: .person, invitedBy: "Robin", canRemove: true)
    chat.members.append(avery)
    for name in ["Cleo", "Marin", "Noor", "Tove", "Iris"] { chat.members.append(Member(seat: name, name: name, kind: .person, invitedBy: "Lee", canRemove: true)) }
    let source = SampleSource(name: "Sam", chats: [chat], messages: sample.messages.filter { $0.key == "kart" }, now: { Sample.now }), s = await store(source)
    try await source.say("The wide corner feels right to all five of us. Could the windmill come back too?", as: avery, in: "kart", replyingTo: "k1")
    try await source.say("Seconded.", as: chat.members.last!, in: "kart", replyingTo: "k1")
    try await source.say("We have screenshots of every lap if that helps.", as: avery, in: "kart", replyingTo: "k6")
    await s.load()
    let small = NSSize(width: 760, height: 520)
    try await shoot(MainWindow(store: s), "crowded-new-replies-minimum", to: out, size: small)
    s.reply(to: "k1")
    try await Task.sleep(for: .milliseconds(150))
    try await shoot(MainWindow(store: s), "crowded-thread", to: out)
    try await shoot(MainWindow(store: s), "crowded-thread-minimum", to: out, size: small)
}
