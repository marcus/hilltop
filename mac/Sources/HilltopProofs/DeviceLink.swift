import AppKit
import HilltopMeet
import SwiftUI

/// `HilltopProofs DIR --device-link`: opening a link from `hilltop device-link`, and duplicate-name disambiguation.
@MainActor func deviceLink(to out: URL) async throws {
    // 1. Opening a device link on another device (no name field, Open Chat button)
    let secondDevice = SampleSource()
    await secondDevice.offer(Sample.deviceInvitation, link: Sample.deviceLink)
    let joining = await store(secondDevice)
    await joining.open(link: Sample.deviceLink)
    try await shoot(MainWindow(store: joining), "join-device-link", to: out)

    // 2. Duplicate-name disambiguation: two people named Sam (you + another Sam)
    let dupStore = await store(Sample.duplicateNames())
    try await shoot(MainWindow(store: dupStore), "duplicate-names", to: out)
}
