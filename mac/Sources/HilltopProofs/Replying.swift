import AppKit
import HilltopMeet
import SwiftUI

/// `HilltopProofs DIR --replying`: a reply on its way, in the chat and in a thread.
@MainActor func replying(to out: URL) async throws {
    let small = NSSize(width: 760, height: 520), source = Sample.source(), s = await store(source)
    guard let room = s.selected?.members else { return }
    func member(_ name: String) -> Member { room.first { $0.name == name }! }
    func shoot(_ name: String, _ size: NSSize = NSSize(width: 980, height: 680), text: DynamicTypeSize = .large) async throws {
        await s.load()
        try await HilltopProofs.shoot(MainWindow(store: s).dynamicTypeSize(text), name, to: out, size: size)
    }
    try await source.expect(replyFrom: member("Finch"), in: "kart", thread: "k1")
    try await shoot("only-in-the-thread")
    s.openThread("k1")
    try await shoot("thread")
    try await shoot("thread-minimum", small)
    s.closeThread()
    try await source.expect(replyFrom: member("Finch"), in: "kart")
    try await shoot("chat")
    try await shoot("chat-minimum", small)
    try await shoot("chat-large-text", text: .accessibility2)
    try await source.expect(replyFrom: member("Juniper"), in: "kart")
    try await source.expect(replyFrom: member("Juniper"), in: "kart", thread: "k1")
    try await shoot("two")
    s.openThread("k1")
    try await shoot("two-thread")
    try await shoot("two-thread-large-text", text: .accessibility2)
    s.closeThread()
    try await source.expect(replyFrom: member("Robin"), in: "kart")
    try await source.expect(replyFrom: member("Lee"), in: "kart")
    try await shoot("four")
    // What it makes way for, in the same place.
    for name in ["Robin", "Lee", "Juniper"] { try await source.expect(replyFrom: member(name), in: "kart", until: .distantPast) }
    try await source.say("The tuning is in.", as: member("Finch"), in: "kart")
    try await shoot("answered")
    // New replies stay below, where they are when the message comes.
    try await source.say("I’ll have the corner by ten.", as: member("Lee"), in: "kart", replyingTo: "k1")
    try await source.expect(replyFrom: member("Wren"), in: "kart")
    try await shoot("with-new-replies")

    // A name that doesn't fit, alone and with others.
    guard var chat = s.selected else { return }
    let avery = Member(seat: "a", name: "Avery Montgomery-Rodriguez from the Tiny Kart playtest group", kind: .person)
    let foxglove = Member(seat: "a", agent: "Foxglove", name: "Foxglove", kind: .agent, owner: avery.name)
    chat.members = room + [avery, foxglove]
    let crowded = SampleSource(name: "Sam", chats: [chat], messages: s.messages.filter { $0.key == "kart" }, now: { Sample.now }), c = await store(crowded)
    for (name, who) in [("long-owner", foxglove), ("long-name", avery), ("long-names", foxglove)] {
        if name == "long-name" { try await crowded.expect(replyFrom: foxglove, in: "kart", until: .distantPast) }
        try await crowded.expect(replyFrom: who, in: "kart")
        await c.load()
        try await HilltopProofs.shoot(MainWindow(store: c), name, to: out, size: small)
    }
}
