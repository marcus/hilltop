import AppKit
import HilltopMeet
import SwiftUI

/// Marks on light, dark, large, small and tall pictures: in the canvas, and in the file that is sent.
@MainActor func renderMarkUp(to out: URL) async throws {
    let art = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-proof-markup-\(ProcessInfo.processInfo.processIdentifier)")
    try FileManager.default.createDirectory(at: art, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: art) }
    let pictures = [
        ("track", try Drawings.track("corner.png", 1600, 1000, in: art)),
        ("night", try Drawings.track("night.png", 2880, 1800, in: art, grass: 0x14201F, road: 0x232A33, bend: 0.6, radius: 0.3)),
        ("sketch", try Drawings.sketch("sketch.png", in: art)),
        ("photo", try Drawings.track("photo.png", 8064, 6048, in: art, grass: 0xD9B979, bend: 0.35, radius: 0.42)),
        ("small", try Drawings.track("small.png", 320, 200, in: art)),
        ("tall", try Drawings.menu("menu.png", in: art)),
        ("flag", try Drawings.flag("flag.png", in: art)),
    ]
    let usual = NSSize(width: 980, height: 680), bar = EdgeInsets(top: 24, leading: 24, bottom: 88, trailing: 24)
    func canvas(_ e: MarkupEditor) -> some View { MarkupCanvas(editor: e, insets: bar).background { Paper() } }
    for (name, picture) in pictures {
        let size = CGSize(width: picture.width, height: picture.height), marks = Markup(marks: sample(size))
        let e = try await MarkupPicture.open(picture.url, markup: marks)
        try await shoot(canvas(e), "canvas-" + name, to: out, size: usual)
        let flat = try await MarkupPicture.flatten(picture.url, marks, to: out.appendingPathComponent("sent-\(name).png"))
        print(name, flat.width, flat.height)
        guard name == "track" else { continue }
        for (i, kind) in ["pen", "arrow", "box", "text", "number", "hide"].enumerated() {
            e.choose(marks.marks[i].id); try await shoot(canvas(e), "chosen-" + kind, to: out, size: usual)
        }
        e.choose(marks.marks[6].id); try await shoot(canvas(e), "smallest", to: out, size: NSSize(width: 760, height: 520))
        e.choose(nil); e.pick(.crop); try await shoot(canvas(e), "crop", to: out, size: usual)
        let cut = try await MarkupPicture.open(picture.url, markup: Markup(marks: marks.marks, crop: CGRect(x: 500, y: 120, width: 760, height: 760)))
        try await shoot(canvas(cut), "crop-kept", to: out, size: usual)
        cut.pick(.crop); try await shoot(canvas(cut), "crop-again", to: out, size: usual)
        cut.pick(.text); cut.place(.text); try await shoot(canvas(cut), "typing", to: out, size: usual)
    }
}

private struct Paper: View {
    @Environment(\.colorScheme) private var look
    var body: some View { let c = look == .dark ? Theme.dark.page : Theme.light.page; Color(red: Double(c >> 16 & 255) / 255, green: Double(c >> 8 & 255) / 255, blue: Double(c & 255) / 255) }
}

/// One of each, at the same places in any picture.
private func sample(_ size: CGSize) -> [Mark] {
    let unit = MarkupPicture.unit(for: size)
    func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * size.width, y: y * size.height) }
    let wave = (0...60).map { i in let t = Double(i) / 60; return at(0.06 + 0.24 * t, 0.62 + 0.05 * sin(t * 15) * (1 - t * 0.5)) }
    var bent = Mark(.arrow, color: .blue, unit: unit, points: [at(0.62, 0.86), at(0.42, 0.5)])
    bent.bend = CGPoint(x: 0, y: -0.28)
    return [
        Mark(.pen, unit: unit, points: wave),
        Mark(.arrow, unit: unit, points: [at(0.3, 0.2), at(0.52, 0.42)]),
        Mark(.box, color: .yellow, unit: unit, points: [at(0.55, 0.36), at(0.74, 0.62)]),
        Mark(.text, unit: unit, points: [at(0.07, 0.1)], text: "Too wide here 🏁"),
        Mark(.number, color: .blue, unit: unit, points: [at(0.8, 0.2)]),
        Mark(.hide, unit: unit, points: [at(0.07, 0.76), at(0.32, 0.88)]),
        bent,
        Mark(.oval, color: .green, width: .thick, unit: unit, points: [at(0.76, 0.66), at(0.92, 0.88)]),
        Mark(.number, color: .white, unit: unit, points: [at(0.88, 0.2)]),
        Mark(.number, color: .black, width: .thick, unit: unit, points: [at(0.88, 0.38)]),
        Mark(.arrow, color: .black, width: .thin, unit: unit, points: [at(0.66, 0.08), at(0.77, 0.16)]),
        Mark(.arrow, color: .yellow, width: .thick, unit: unit, points: [at(0.42, 0.94), at(0.56, 0.72)]),
    ]
}
