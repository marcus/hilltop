import AppKit
import HilltopMeet

/// Pictures for the renders, drawn here so that nothing is borrowed.
@MainActor enum Drawings {
    static func make(_ name: String, _ w: Int, _ h: Int, in folder: URL, _ draw: (CGContext, CGRect) -> Void) throws -> Sample.Drawing {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(c, CGRect(x: 0, y: 0, width: w, height: h))
        let url = folder.appendingPathComponent(name)
        try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: url)
        return .init(name: name, url: url, width: w, height: h)
    }
    static func color(_ hex: Int) -> CGColor { CGColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1) }

    /// A track from above: grass, a corner, striped curbs, trees and a kart.
    static func track(_ name: String, _ w: Int, _ h: Int, in folder: URL, grass: Int = 0x7DB46C, road: Int = 0x59616B, bend: Double = 0.5, radius: Double = 0.34) throws -> Sample.Drawing {
        try make(name, w, h, in: folder) { c, r in
            c.setFillColor(color(grass)); c.fill(r)
            c.setFillColor(color(grass).copy(alpha: 1)!)
            for i in 0..<14 where i % 2 == 0 {
                c.setFillColor(CGColor(gray: 1, alpha: 0.07)); c.fill(CGRect(x: Double(i) * r.width / 14, y: 0, width: r.width / 14, height: r.height))
            }
            let unit = min(r.width, r.height), p = CGMutablePath()
            let corner = CGPoint(x: r.width * (0.3 + bend * 0.5), y: r.height * 0.7)
            p.move(to: CGPoint(x: -unit, y: r.height * 0.22))
            p.addArc(tangent1End: CGPoint(x: corner.x, y: r.height * 0.22), tangent2End: CGPoint(x: corner.x, y: r.height * 1.4), radius: unit * radius)
            p.addLine(to: CGPoint(x: corner.x, y: r.height * 1.4))
            for (width, hex, dash) in [(0.30, 0xF4F1EA, []), (0.30, 0xD9503F, [unit * 0.05, unit * 0.05]), (0.25, road, []), (0.008, 0xF4F1EA, [unit * 0.06, unit * 0.06])] as [(Double, Int, [Double])] {
                c.addPath(p); c.setLineWidth(unit * width); c.setStrokeColor(color(hex)); c.setLineDash(phase: 0, lengths: dash.map { CGFloat($0) }); c.strokePath()
            }
            c.setLineDash(phase: 0, lengths: [])
            for (x, y, s) in [(0.08, 0.78, 0.07), (0.17, 0.9, 0.05), (0.2, 0.68, 0.06), (0.9, 0.2, 0.07), (0.95, 0.34, 0.05), (0.38, 0.86, 0.06), (0.93, 0.86, 0.06)] {
                let at = CGRect(x: r.width * x, y: r.height * y, width: unit * s * 2, height: unit * s * 2)
                c.setFillColor(CGColor(gray: 0, alpha: 0.16)); c.fillEllipse(in: at.offsetBy(dx: unit * 0.012, dy: -unit * 0.016))
                c.setFillColor(color(0x3F7F52)); c.fillEllipse(in: at)
                c.setFillColor(color(0x5FA36B)); c.fillEllipse(in: at.insetBy(dx: unit * s * 0.45, dy: unit * s * 0.45).offsetBy(dx: -unit * s * 0.15, dy: unit * s * 0.15))
            }
            c.saveGState()
            c.translateBy(x: corner.x - unit * 0.52, y: r.height * 0.22); c.rotate(by: 0.12)
            let k = unit * 0.07
            c.setFillColor(color(0x20252B)); for (x, y) in [(-0.75, -0.62), (0.45, -0.62), (-0.75, 0.4), (0.45, 0.4)] { c.fill(CGRect(x: x * k, y: y * k, width: k * 0.36, height: k * 0.24)) }
            c.addPath(CGPath(roundedRect: CGRect(x: -k, y: -k * 0.42, width: k * 2, height: k * 0.84), cornerWidth: k * 0.3, cornerHeight: k * 0.3, transform: nil)); c.setFillColor(color(0xF2B63C)); c.fillPath()
            c.setFillColor(color(0xFFFFFF)); c.fillEllipse(in: CGRect(x: -k * 0.35, y: -k * 0.26, width: k * 0.52, height: k * 0.52))
            c.restoreGState()
        }
    }

    /// A phone screen taller than anything else, with a list of tracks.
    static func menu(_ name: String, in folder: URL) throws -> Sample.Drawing {
        try make(name, 900, 3600, in: folder) { c, r in
            c.setFillColor(color(0x1F3B57)); c.fill(r)
            for i in 0..<15 {
                let row = CGRect(x: 60, y: r.height - 360 - Double(i) * 215, width: 780, height: 180)
                c.addPath(CGPath(roundedRect: row, cornerWidth: 36, cornerHeight: 36, transform: nil)); c.setFillColor(color([0x2F5D86, 0x3B6F9C][i % 2])); c.fillPath()
                c.setFillColor(color([0xF2B63C, 0x7DB46C, 0xE2725B, 0x9ED2F0][i % 4])); c.fillEllipse(in: CGRect(x: 96, y: row.minY + 35, width: 110, height: 110))
                c.setFillColor(CGColor(gray: 1, alpha: 0.9)); c.fill(CGRect(x: 250, y: row.midY + 8, width: 260 + Double(i * 37 % 160), height: 26))
                c.setFillColor(CGColor(gray: 1, alpha: 0.4)); c.fill(CGRect(x: 250, y: row.midY - 36, width: 180 + Double(i * 53 % 120), height: 18))
            }
        }
    }
    /// A sketch on white paper.
    static func sketch(_ name: String, in folder: URL) throws -> Sample.Drawing {
        try make(name, 1200, 900, in: folder) { c, r in
            c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(r)
            c.setStrokeColor(color(0x33414F)); c.setLineWidth(9); c.setLineCap(.round)
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 180, y: 250)); p.addCurve(to: CGPoint(x: 1000, y: 300), control1: CGPoint(x: 420, y: 140), control2: CGPoint(x: 820, y: 120))
            p.addCurve(to: CGPoint(x: 650, y: 560), control1: CGPoint(x: 1150, y: 470), control2: CGPoint(x: 800, y: 480))
            p.addCurve(to: CGPoint(x: 260, y: 690), control1: CGPoint(x: 520, y: 640), control2: CGPoint(x: 420, y: 790))
            p.addCurve(to: CGPoint(x: 180, y: 250), control1: CGPoint(x: 80, y: 580), control2: CGPoint(x: 60, y: 330))
            c.addPath(p); c.strokePath()
            c.setStrokeColor(color(0xD9503F)); c.setLineWidth(7); c.strokeEllipse(in: CGRect(x: 900, y: 240, width: 200, height: 200))
        }
    }
    static func flag(_ name: String, in folder: URL) throws -> Sample.Drawing {
        try make(name, 64, 64, in: folder) { c, r in
            for x in 0..<8 { for y in 0..<8 { c.setFillColor((x + y) % 2 == 0 ? color(0x20252B) : color(0xFFFFFF)); c.fill(CGRect(x: x * 8, y: y * 8, width: 8, height: 8)) } }
        }
    }
}

@MainActor func renderFiles(to out: URL) async throws {
    let art = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-proof-art-\(ProcessInfo.processInfo.processIdentifier)")
    try FileManager.default.createDirectory(at: art, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: art) }
    let corner = try Drawings.track("corner.png", 1600, 1000, in: art)
    let three = [try Drawings.track("wider.png", 1200, 900, in: art, bend: 0.75, radius: 0.5), try Drawings.track("sand.png", 1200, 900, in: art, grass: 0xD9B979, bend: 0.35, radius: 0.42),
                 try Drawings.track("night.png", 900, 1200, in: art, grass: 0x2F5A55, road: 0x3A434E, bend: 0.6, radius: 0.3)]
    let wide = try Drawings.track("whole-track.png", 3200, 600, in: art, bend: 0.8), tall = try Drawings.menu("menu.png", in: art)
    let white = try Drawings.sketch("sketch.png", in: art), small = try Drawings.flag("flag.png", in: art)
    let smallest = NSSize(width: 760, height: 520), usual = NSSize(width: 980, height: 680), full = NSSize(width: 1728, height: 1080)
    func shot(_ s: ChatStore, _ name: String, _ size: NSSize) async throws {
        try await Task.sleep(for: .milliseconds(200))
        try await shoot(MainWindow(store: s), name, to: out, size: size)
    }

    let sharing = await store(await Sample.sharing(corner: corner, three: three))
    try await shot(sharing, "1-sharing", usual)
    try await shot(sharing, "1-sharing-tall", NSSize(width: 980, height: 1180))
    try await shot(sharing, "1-sharing-smallest", smallest)
    try await shot(sharing, "1-sharing-full", full)
    let notes = art.appendingPathComponent("drift notes.txt")
    try Data("Raise the grip to 0.7\n".utf8).write(to: notes)
    sharing.attach([.file(corner.url), .file(tall.url), .file(notes)])
    await sharing.attached()
    try await shot(sharing, "2-waiting", usual)
    sharing.keep.drafts["kart"] = "The corner from above, the menu, and what I changed."
    try await shot(sharing, "2-waiting-words", usual)
    sharing.attach(three.map { .file($0.url) } + [.file(white.url), .file(small.url)])
    await sharing.attached()
    try await shot(sharing, "2-waiting-many-smallest", smallest)
    try await shoot(MainWindow(store: sharing).environment(\.previewPointer, true), "2-dropping", to: out, size: usual)
    sharing.viewPicture(0)
    try await shot(sharing, "3-viewer", usual)
    try await shot(sharing, "3-viewer-smallest", smallest)
    try await shot(sharing, "3-viewer-full", full)

    let shapes = await store(await Sample.shapes(wide: wide, tall: tall, small: small, white: white, many: [corner] + three))
    try await shot(shapes, "4-shapes", NSSize(width: 980, height: 1560))
    let long = await store(await Sample.tall(tall))
    try await shot(long, "5-tall", usual)
    long.viewPicture(0)
    try await shot(long, "5-tall-viewer", usual)

    let torn = art.appendingPathComponent("torn.png")
    try Data("torn".utf8).write(to: torn)
    let troubles = await store(await Sample.troubles(corner: corner, other: three[0], damaged: Sample.Drawing(name: "torn.png", url: torn, width: 1200, height: 900)))
    troubles.openRow("stuckfile")
    try await shot(troubles, "6-troubles", NSSize(width: 980, height: 1180))
    try await shot(troubles, "6-troubles-smallest", smallest)
}
