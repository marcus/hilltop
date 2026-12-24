import AppKit
import HilltopMeet
import SwiftUI

/// `HilltopProofs DIR --talk`: links that read like names, a diff, and long code that folds.
@MainActor func talk(to out: URL) async throws {
    let small = NSSize(width: 760, height: 520), usual = NSSize(width: 980, height: 680)
    func chat(_ said: [(String, String)]) async throws -> ChatStore {
        let source = Sample.source(), s = await store(source)
        for (name, text) in said { try await source.say(text, as: s.selected!.members.first { $0.name == name }!, in: "kart") }
        await s.load()
        return s
    }
    for (name, said) in [("links", Sample.linksTalk), ("diff", Sample.diffTalk), ("folded", Sample.foldedTalk)] {
        let s = try await chat(said)
        try await shoot(MainWindow(store: s), name, to: out, size: usual)
        try await shoot(MainWindow(store: s), "\(name)-minimum", to: out, size: small)
        s.keep.textStep = 5
        try await shoot(MainWindow(store: s), "\(name)-large-text", to: out, size: usual)
        s.keep.textStep = 0
        let first = s.messages["kart"]!.last!
        s.openThread(first.threadID)
        try await shoot(MainWindow(store: s).environment(\.previewControls, "*"), "\(name)-thread", to: out, size: usual)
    }
}
