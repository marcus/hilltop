import AppKit
import HilltopMeet
import SwiftUI

/// `HilltopProofs DIR --shared`: pictures, files and links in Chat Info.
@MainActor func renderShared(to out: URL) async throws {
    let art = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-proof-shared-\(ProcessInfo.processInfo.processIdentifier)")
    try FileManager.default.createDirectory(at: art, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: art) }
    let drawings = [try Drawings.track("corner.png", 1600, 1000, in: art), try Drawings.track("sand.png", 1200, 900, in: art, grass: 0xD9B979, bend: 0.35, radius: 0.42),
                    try Drawings.track("night.png", 900, 1200, in: art, grass: 0x2F5A55, road: 0x3A434E, bend: 0.6, radius: 0.3), try Drawings.menu("menu.png", in: art), try Drawings.sketch("sketch.png", in: art)]
    let usual = NSSize(width: 980, height: 680), smallest = NSSize(width: 760, height: 520)
    func open(_ source: SampleSource, _ page: SharedKind? = nil) async throws -> ChatStore {
        let s = await store(source)
        s.showsInfo = true
        try await Task.sleep(for: .milliseconds(150))
        s.sharedPage = page
        return s
    }
    let plenty = try await open(Sample.plenty(drawings))
    try await shoot(MainWindow(store: plenty), "info", to: out, size: usual)
    try await shoot(MainWindow(store: plenty), "info-smallest", to: out, size: smallest)
    for kind in SharedKind.allCases where kind != .decisions {
        plenty.sharedPage = kind
        try await Task.sleep(for: .milliseconds(150))
        try await shoot(MainWindow(store: plenty), kind.rawValue, to: out, size: usual)
        try await shoot(MainWindow(store: plenty), kind.rawValue + "-smallest", to: out, size: smallest)
    }
    plenty.keep.textStep = 5
    try await shoot(MainWindow(store: plenty), "links-large-text", to: out, size: usual)
    let few = try await open(Sample.sharing(corner: drawings[0], three: []))
    try await shoot(MainWindow(store: few), "few", to: out, size: usual)
    let none = try await open(Sample.source())
    try await shoot(MainWindow(store: none), "none", to: out, size: usual)
    for count in [4, 12, 50] {
        let sample = try await open(Sample.decisions(drawings[2], members: count))
        try await shoot(MainWindow(store: sample), "members-\(count)", to: out, size: usual)
        if count == 4 {
            sample.sharedPage = .decisions
            try await shoot(MainWindow(store: sample), "decisions", to: out, size: usual)
        } else if count == 12 {
            sample.keep.textStep = 5
            try await shoot(MainWindow(store: sample), "members-large-text", to: out, size: smallest)
        } else {
            try await shoot(MainWindow(store: sample), "members-smallest", to: out, size: smallest)
            try await shoot(MainWindow(store: sample), "members-full", to: out, size: NSSize(width: 1512, height: 982))
        }
    }
    let whole = try await open(Sample.decisions(drawings[2], members: 50, whole: true))
    try await shoot(MainWindow(store: whole), "whole", to: out, size: usual)
}
