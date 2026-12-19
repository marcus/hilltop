import AppKit
import HilltopMeet
import SwiftUI

/// `HilltopProofs DIR --paused`: agents paused, in the states that could crowd the message box.
@MainActor func paused(to out: URL) async throws {
    let s = await store(Sample.source())
    s.showsInfo = true
    try await shoot(MainWindow(store: s), "agents-awake-info", to: out)
    s.showsInfo = false
    s.setPaused("kart", true)
    try await Task.sleep(for: .milliseconds(100))
    await s.load()
    try await shoot(MainWindow(store: s), "agents-paused", to: out)
    s.keep.drafts["kart"] = "Nobody wake Finch, but what if the last corner had a windmill you could drift through?\nI can sketch it tonight."
    s.reply(to: "k4")
    try await shoot(MainWindow(store: s), "agents-paused-replying", to: out)
    s.showsInfo = true
    for (label, size) in [("minimum", NSSize(width: 760, height: 520)), ("usual", NSSize(width: 980, height: 680)), ("fullscreen", NSSize(width: 1728, height: 1117))] {
        try await shoot(MainWindow(store: s), "agents-paused-info-" + label, to: out, size: size)
    }
    s.showsInfo = false; s.reply(to: nil); s.keep.drafts["kart"] = nil
    s.setPaused("kart", false)
    try await Task.sleep(for: .milliseconds(100))
    await s.load()
    try await shoot(MainWindow(store: s), "agents-resumed", to: out)
}
