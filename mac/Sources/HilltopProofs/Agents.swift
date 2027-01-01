import AppKit
import HilltopMeet
import SwiftUI

/// `HilltopProofs DIR --agents`: agents that wait for their name and agents that don't, one that hasn't seen a message, and a message being edited.
@MainActor func agents(to out: URL) async throws {
    let smallest = NSSize(width: 760, height: 520), full = NSSize(width: 1728, height: 1117)
    for (name, source) in [("hello", Sample.hello()), ("hello-long", Sample.hello(long: true)), ("hello-sent", Sample.hello(sent: true)), ("hello-seen", Sample.hello(sent: true, seen: true))] {
        let chat = await store(source)
        try await shoot(MainWindow(store: chat), name, to: out, size: smallest)
        if name == "hello" { try await shoot(MainWindow(store: chat), name + "-full", to: out, size: full) }
    }
    let source = Sample.source(), s = await store(source), sam = s.selected!.me!
    func both(_ name: String) async throws { try await shoot(MainWindow(store: s), name, to: out); try await shoot(MainWindow(store: s), name + "-smallest", to: out, size: smallest) }
    s.showsInfo = true
    try await both("agents-wait-info"); try await shoot(MainWindow(store: s), "agents-wait-info-fullscreen", to: out, size: full)
    s.reply(to: "k4")
    try await both("agents-name"); try await shoot(MainWindow(store: s), "agents-name-fullscreen", to: out, size: full)
    s.closeThread()

    try await source.say("@Finch and @Juniper, can one of you try it with rain?", as: sam, in: "kart")
    await s.load(); s.now = { Sample.now.addingTimeInterval(120) }
    try await both("agents-not-seen")
    s.now = { Sample.now }
    s.editLast(); try await both("agents-editing")
    s.keep.edits["kart"]?.text = "@Finch and @Juniper, can one of you try it with rain?\n\nThese are the ones I mean:\n- the **last** corner\n- the bridge, with `drift_grip` at 0.7"
    try await both("agents-editing-long")
    s.cancelEdit(in: "kart")
    try await source.say("The bridge gets slippery too.", as: sam, in: "kart", replyingTo: "k1")
    await s.load(); s.reply(to: "k1"); try await Task.sleep(for: .milliseconds(200)); s.editLast(in: "k1")
    try await both("agents-editing-thread")
    s.cancelEdit(in: "kart/k1"); s.closeThread()

    s.setPaused("kart", false)
    try await Task.sleep(for: .milliseconds(100))
    await s.load()
    try await both("agents-answer"); s.showsInfo = true; try await both("agents-answer-info")
}
