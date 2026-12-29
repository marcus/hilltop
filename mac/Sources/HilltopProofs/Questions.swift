import AppKit
@testable import HilltopMeet
import SwiftUI

/// An agent's question in every state: wide, in the smallest window, in a thread, and with large text.
@MainActor func questions(to out: URL) async throws {
    let art = FileManager.default.temporaryDirectory.appendingPathComponent("Hilltop drawings")
    try FileManager.default.createDirectory(at: art, withIntermediateDirectories: true)
    let looks = [try Drawings.track("painterly.png", 1600, 1000, in: art, bend: 0.7), try Drawings.track("pixel.png", 1600, 1000, in: art, grass: 0x2F5A55, road: 0x3A434E, bend: 0.4), try Drawings.track("flat.png", 1600, 1000, in: art, grass: 0xD9B979, bend: 0.55, radius: 0.4)]
    let usual = NSSize(width: 980, height: 680), small = NSSize(width: 760, height: 620)
    let only = ProcessInfo.processInfo.environment["ONLY"].map { $0.split(separator: ",").map(String.init) }
    for ask in Sample.Ask.allCases where only?.contains(ask.rawValue) != false {
        let s = await store(Sample.question(ask, looks: looks))
        try await shoot(MainWindow(store: s), ask.rawValue, to: out, size: ask == .many || ask.rawValue.hasPrefix("set") ? NSSize(width: 980, height: 1000) : usual)
        guard [.asked, .answered, .decided, .several, .sentences, .words, .among, .set, .setAnswered].contains(ask) else { continue }
        if ask != .among { try await shoot(MainWindow(store: s).dynamicTypeSize(.accessibility2), ask.rawValue + "-large-text", to: out, size: NSSize(width: 980, height: 1300)) }
        s.openThread("ask")
        try await shoot(MainWindow(store: s), ask.rawValue + "-thread", to: out, size: small)
    }
    if only?.contains("news") != false {
        let hero = try Drawings.track("hero.png", 1600, 800, in: art, bend: 0.6)
        for (name, picture) in [("news", hero), ("news-plain", nil)] {
            let s = await store(Sample.announcement(picture))
            try await shoot(MainWindow(store: s), name, to: out, size: usual); s.openThread("news"); try await shoot(MainWindow(store: s), name + "-thread", to: out, size: small)
        }
    }
    if only?.contains("set-writing") != false {
        let tall = NSSize(width: 980, height: 1000), s = await store(Sample.question(.set, looks: looks))
        s.answer("ask", 0, with: nil, choices: [0]); s.answer("ask", 1, with: "But not before Friday", choices: [0]); try await shoot(MainWindow(store: s), "set-marked", to: out, size: tall)
        s.viewing = Viewing(message: "ask", file: "pixel", among: true, part: 0); try await shoot(MainWindow(store: s), "set-viewer", to: out, size: usual)
        let c = await store(Sample.question(.setAnswered, looks: looks))
        c.changeAnswers("ask"); try await shoot(MainWindow(store: c), "set-changing", to: out, size: tall)
        c.keep.answering = [:]; c.beginClosing("ask"); c.answer("ask", 0, with: nil, choices: [0]); try await shoot(MainWindow(store: c), "set-closing", to: out, size: tall)
        let l = await store(Sample.question(.setDecided, looks: looks))
        l.answer("ask", 0, with: "Painterly, but dar", choices: nil); try await shoot(MainWindow(store: l), "set-left", to: out, size: tall)
    }
    guard only == nil || only?.contains("writing") == true else { return }
    // Words on their way, choices that are marked, and the viewer.
    let s = await store(Sample.question(.asked, looks: looks))
    s.answer("ask", with: "Neither, but show me the first one ", choices: nil)
    try await shoot(MainWindow(store: s), "writing", to: out, size: usual)
    let m = await store(Sample.question(.several, looks: looks))
    m.answer("ask", with: nil, choices: [0, 1])
    try await shoot(MainWindow(store: m), "marked", to: out, size: usual)
    let n = await store(Sample.question(.asked, looks: looks))
    n.answer("ask", with: nil, choices: [0]); try await shoot(MainWindow(store: n), "chosen", to: out, size: usual)
    n.answer("ask", with: "With bolder shapes, please", choices: [0]); try await shoot(MainWindow(store: n), "noted-first", to: out, size: usual)
    n.openThread("ask"); try await shoot(MainWindow(store: n), "noted-first-thread", to: out, size: small)
    let l = await store(Sample.question(.decided, looks: looks))
    l.answer("ask", with: "With bolder sha", choices: nil); try await shoot(MainWindow(store: l), "left", to: out, size: usual)
    let v = await store(Sample.question(.asked, looks: looks))
    v.viewChoice(0, of: "ask")
    try await shoot(MainWindow(store: v), "viewer", to: out, size: usual)
    v.viewing = nil; v.answer("ask", with: nil, choices: [1]); v.viewChoice(1, of: "ask")
    try await shoot(MainWindow(store: v), "viewer-chosen", to: out, size: usual)
    v.keep.sidebarCollapsed = true; v.viewing = nil; v.answer("ask", with: nil, choices: nil)
    try await shoot(MainWindow(store: v), "sidebar-collapsed", to: out, size: usual)
    let c = await store(Sample.question(.noted, looks: looks))
    c.beginClosing("ask"); try await shoot(MainWindow(store: c), "closing-empty", to: out, size: usual)
    c.keep.answering["ask"]?.choices = [0]; c.keep.answering["ask"]?.text = "Robin and I agreed on the call."
    try await shoot(MainWindow(store: c), "closing", to: out, size: usual)
    let earlier = Sample.question(.asked, looks: looks), e = await store(earlier)
    try await e.openAfterMore(earlier)
    try await shoot(MainWindow(store: e), "earlier", to: out, size: usual)
    let g = await store(Sample.groups())
    await g.ask("Which look for the start screen?", in: "menu"); await g.ask("May I move the save files?", in: "tracks")
    try await shoot(MainWindow(store: g), "groups", to: out, size: usual)
    try await shoot(MainWindow(store: g).dynamicTypeSize(.accessibility2), "groups-large-text", to: out, size: usual)
    g.keep.folded = ["g-kart"]
    try await shoot(MainWindow(store: g), "groups-folded", to: out, size: usual)
}
