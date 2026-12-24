import AppKit
import HilltopMeet
import SwiftUI

/// `HilltopProofs DIR --text-size`: View > Make Text Bigger and Make Text Smaller, everywhere they reach.
@MainActor func textSize(to out: URL) async throws {
    let small = NSSize(width: 760, height: 520), usual = NSSize(width: 980, height: 680)
    let s = await store(Sample.source())
    s.keep.drafts["kart"] = "I can draw the **skid marks** tonight, and `grip` stays at 0.7."
    for (name, step) in [("smallest", -2), ("actual", 0), ("bigger", 2), ("biggest", 5)] {
        s.keep.textStep = step
        s.showsInfo = false; s.closeThread()
        try await shoot(MainWindow(store: s), "chat-\(name)", to: out, size: usual)
        guard step != 0 else { continue }
        try await shoot(MainWindow(store: s), "chat-\(name)-minimum", to: out, size: small)
        s.showsInfo = true
        try await shoot(MainWindow(store: s), "info-\(name)", to: out, size: usual)
        s.openThread("k1")
        try await shoot(MainWindow(store: s), "thread-\(name)", to: out, size: usual)
    }
}
