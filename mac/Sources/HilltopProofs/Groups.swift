import AppKit
import HilltopMeet
import SwiftUI

/// Groups in the list of chats.
@MainActor func groups(to out: URL) async throws {
    let small = NSSize(width: 760, height: 520)
    let s = await store(Sample.groups())
    try await shoot(MainWindow(store: s), "list", to: out)
    try await shoot(MainWindow(store: s), "list-minimum", to: out, size: small)
    let many = await store(Sample.manyGroups())
    try await shoot(MainWindow(store: many), "many", to: out, size: NSSize(width: 980, height: 1070))
}
