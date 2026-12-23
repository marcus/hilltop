import AppKit
import HilltopMeet
import SwiftUI

/// `HilltopProofs DIR --device-link`: Use on Another Device and duplicate-name disambiguation.
@MainActor func deviceLink(to out: URL) async throws {
    // 1. Chat Info (signed out) with Use on Another Device and an open device link
    let source = Sample.source()
    let s = await store(source)
    _ = await s.makeLink(sharingEverything: false)
    let made = await s.makeDeviceLink(for: "kart")
    s.showsInfo = true
    try await Task.sleep(for: .milliseconds(100))
    try await shoot(MainWindow(store: s), "info-device-link", to: out, size: NSSize(width: 980, height: 840))

    // 2. Chat Info (signed in): Use on Another Device must not appear
    let signedInSource = Sample.source()
    await signedInSource.configureAccount(username: "sam", email: "sam@example.org", emailEnabled: true)
    let signedIn = await store(signedInSource)
    signedIn.showsInfo = true
    try await Task.sleep(for: .milliseconds(100))
    try await shoot(MainWindow(store: signedIn), "info-signed-in", to: out)

    // 3. Use on Another Device QR sheet (normal, offline/pending, error)
    guard let chat = s.selected else { return }
    let sheetSize = NSSize(width: 420, height: 430)
    try await shoot(DeviceLinkSheet(store: s, chat: chat, initialLink: made, close: {}).modifier(Themed()), "sheet-device-link", to: out, size: sheetSize)

    var pending = made
    pending?.pending = true
    try await shoot(DeviceLinkSheet(store: s, chat: chat, initialLink: pending, close: {}).modifier(Themed()), "sheet-device-link-offline", to: out, size: NSSize(width: 420, height: 460))

    try await shoot(DeviceLinkSheet(store: s, chat: chat, initialProblem: "Couldn’t connect. Try again when you’re back online.", close: {}).modifier(Themed()), "sheet-device-link-error", to: out, size: NSSize(width: 420, height: 220))

    // 4. Opening a device link on another device (no name field, Open Chat button)
    let secondDevice = SampleSource()
    await secondDevice.offer(Sample.deviceInvitation, link: Sample.deviceLink)
    let joining = await store(secondDevice)
    await joining.open(link: Sample.deviceLink)
    try await shoot(MainWindow(store: joining), "join-device-link", to: out)

    // 5. Duplicate-name disambiguation: two people named Sam (you + another Sam)
    let dupStore = await store(Sample.duplicateNames())
    try await shoot(MainWindow(store: dupStore), "duplicate-names", to: out)
}
