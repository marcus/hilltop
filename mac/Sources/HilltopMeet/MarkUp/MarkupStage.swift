import QuartzCore
import SwiftUI

/// The picture and its marks as layers, in the picture's own pixels. Outlines stay sharp at any zoom, and only the mark in hand is drawn again.
@MainActor final class MarkupStage {
    /// Clips to the part that is kept, as the sent picture does.
    let layer = Still()
    /// Handles sit above and may reach past the edge of the picture.
    let handles = Still()
    private let picture = Still(), marks = Still(), halo = Still(), shade = StillShape(), frame = StillShape(), thirds = StillShape()
    private var drawn: [Mark.ID: (mark: Mark, label: Int, words: Bool, layer: Still)] = [:]
    private var morph: Morph?
    var accent: UInt32 = Theme.light.accent
    /// Points on screen for one pixel.
    private(set) var scale = 1.0
    var moves = true
    /// The part of the picture on the paper, and how wide the paper is before any zoom.
    private var shown = CGRect.zero, width = 1.0
    private(set) var space = CGSize.zero
    private var insets = EdgeInsets(), wasCropping = false

    init(_ image: CGImage, _ size: CGSize) {
        layer.masksToBounds = true
        for l in [layer, handles, picture, marks, halo] { l.anchorPoint = .zero }
        picture.contents = image; picture.contentsGravity = .resize; picture.minificationFilter = .trilinear
        picture.frame = CGRect(origin: .zero, size: size)
        shade.fillColor = CGColor(gray: 0, alpha: 0.55); shade.fillRule = .evenOdd; shade.opacity = 0
        for l in [picture, marks, shade] { layer.addSublayer(l) }
        marks.addSublayer(halo)
        frame.fillColor = nil; frame.strokeColor = .hex(0xFFFFFF); thirds.fillColor = nil; thirds.strokeColor = CGColor(gray: 1, alpha: 0.5)
    }

    // MARK: Where it is

    /// Where the paper goes after the window, the bar or the crop changed. Nothing when it can stay where it is.
    func rest(_ e: MarkupEditor, in space: CGSize, _ insets: EdgeInsets) -> CGRect? {
        // Crop starts from all of it, because its edges have to be in reach.
        let cropping = e.tool == .crop, again = cropping && !wasCropping
        wasCropping = cropping
        guard shown != e.shown || self.space != space || self.insets != insets || again else { return nil }
        let from = shown, was = e.pictureFrame, cropped = from != .zero && from != e.shown && self.space == space
        // Known before the paper moves, because moving it asks again.
        (shown, self.space, self.insets) = (e.shown, space, insets)
        let to = MarkupCanvas.restingFrame(for: shown.size, in: space, insets: insets)
        width = to.width
        for l in [layer, handles] {
            l.bounds = shown; l.setAffineTransform(.init(scaleX: width / shown.width, y: width / shown.width))
            guard cropped, moves, was.width > 0 else { continue }
            // The kept part grows into place, or the rest comes back around it.
            let place = CABasicAnimation(keyPath: "position"), size = CABasicAnimation(keyPath: "transform"), part = CABasicAnimation(keyPath: "bounds")
            place.fromValue = CGPoint(x: was.minX - to.minX, y: was.minY - to.minY)
            size.fromValue = CATransform3DMakeScale(was.width / from.width, was.width / from.width, 1)
            part.fromValue = from
            for a in [place, size, part] { a.duration = 0.24; a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut); l.add(a, forKey: a.keyPath) }
        }
        return to
    }
    func update(_ e: MarkupEditor, zoom: Double) {
        scale = width / shown.width * zoom
        e.beyond = (Grip.size / 2 + 3) / scale
        update(e)
    }
    /// From the paper to the picture, and back.
    func toPixels(_ r: CGRect) -> CGRect {
        let k = shown.width / width
        return CGRect(x: shown.minX + r.minX * k, y: shown.minY + r.minY * k, width: r.width * k, height: r.height * k)
    }
    func toPixels(_ p: CGPoint) -> CGPoint { toPixels(CGRect(origin: p, size: .zero)).origin }
    func onPaper(_ r: CGRect) -> CGRect {
        let k = width / shown.width
        return CGRect(x: (r.minX - shown.minX) * k, y: (r.minY - shown.minY) * k, width: r.width * k, height: r.height * k)
    }

    // MARK: What it shows

    private func update(_ e: MarkupEditor) {
        // Stretched or undone before it had settled.
        if let clean = morph?.clean, e.mark(clean.id) != clean { endMorph() }
        let all = e.current, numbers = all.filter { $0.kind == .number }.map(\.id), gone = Set(drawn.keys).subtracting(all.map(\.id))
        for id in gone { drawn.removeValue(forKey: id)?.layer.removeFromSuperlayer() }
        for (i, m) in all.enumerated() {
            let label = e.firstNumber + (numbers.firstIndex(of: m.id) ?? 0), words = m.id != e.typing
            var one = drawn[m.id] ?? (m, label, !words, Still())
            if one.layer.superlayer == nil { marks.addSublayer(one.layer) }
            if one.layer.sublayers == nil || one.mark != m || one.label != label || one.words != words {
                fill(one.layer, words ? MarkShape.parts(m, label: label) : MarkShape.blank(m))
                one.mark = m; one.label = label; one.words = words
            }
            one.layer.zPosition = Double(i)
            one.layer.isHidden = morph?.clean.id == m.id
            drawn[m.id] = one
        }
        let chosen = e.tool == .crop ? nil : e.mark(e.chosen)
        fill(halo, chosen.map { MarkShape.halo($0, accent, by: 2 / scale) } ?? [])
        // Over the marks below it, and under its own.
        halo.zPosition = Double(all.firstIndex { $0.id == chosen?.id } ?? 0) - 0.5
        dim(e)
        grips(e, chosen)
    }

    /// Draws a pen stroke a little ahead of the hand. What is kept is only where it went.
    func ahead(_ e: MarkupEditor, _ next: [MarkupEditor.Touch]) {
        guard var m = e.live, m.kind == .pen, !next.isEmpty, let layer = drawn[m.id]?.layer else { return }
        m.points += next.map(\.at)
        m.pressure = m.pressure.map { $0 + next.map { $0.pressure ?? 0.3 } }
        fill(layer, MarkShape.parts(m))
        drawn[m.id]?.mark = m
    }

    private func fill(_ layer: CALayer, _ parts: [MarkShape.Part]) {
        // Layers are kept, because a stroke changes many times a second.
        let had = (layer.sublayers ?? []).compactMap { $0 as? StillShape }
        for (i, part) in parts.enumerated() {
            let l = i < had.count ? had[i] : StillShape()
            if i >= had.count { l.lineCap = .round; l.lineJoin = .round; layer.addSublayer(l) }
            l.path = part.path; l.lineWidth = part.line
            l.fillColor = part.filled ? .hex(part.color) : nil
            l.strokeColor = part.line > 0 ? .hex(part.color) : nil
            l.sublayers = nil
            if let (image, at) = part.picture {
                let face = Still()
                face.contents = image; face.frame = at; l.addSublayer(face)
            }
        }
        had.dropFirst(parts.count).forEach { $0.removeFromSuperlayer() }
    }

    private func dim(_ e: MarkupEditor) {
        let cropping = e.tool == .crop
        for l in [frame, thirds] { l.isHidden = !cropping }
        if shade.opacity != (cropping ? 1 : 0) {
            shade.opacity = cropping ? 1 : 0
            if moves, shade.path != nil {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = cropping ? 0 : 1; fade.duration = 0.24; shade.add(fade, forKey: nil)
            }
        }
        guard cropping else { return }
        let all = CGMutablePath(), r = e.crop
        all.addRect(CGRect(origin: .zero, size: e.size)); all.addRect(r); shade.path = all
        frame.path = CGPath(rect: r, transform: nil); frame.lineWidth = 1.5 / scale
        thirds.isHidden = e.liveCrop == nil; thirds.lineWidth = 0.75 / scale
        let lines = CGMutablePath()
        for i in 1...2 {
            let x = r.minX + r.width * Double(i) / 3, y = r.minY + r.height * Double(i) / 3
            lines.addLines(between: [CGPoint(x: x, y: r.minY), CGPoint(x: x, y: r.maxY)]); lines.addLines(between: [CGPoint(x: r.minX, y: y), CGPoint(x: r.maxX, y: y)])
        }
        thirds.path = lines
    }

    /// The same size on screen at any zoom.
    private func grips(_ e: MarkupEditor, _ chosen: Mark?) {
        handles.sublayers?.forEach { if $0 !== frame, $0 !== thirds { $0.removeFromSuperlayer() } }
        if frame.superlayer == nil { handles.addSublayer(thirds); handles.addSublayer(frame) }
        // Out of the way while something new is drawn or moved.
        let list = e.tool == .crop ? Grip.around(e.crop, edges: true) : e.isDrawing && e.live != nil && !e.isShaping || e.isTyping ? [] : chosen.map { Grip.all($0, beyond: e.beyond) } ?? []
        for g in list {
            let l = StillShape()
            var size = CGSize(width: Grip.size, height: Grip.size)
            switch g.kind {
            case .bend: size = CGSize(width: Grip.size * 0.8, height: Grip.size * 0.8)
            case .side(let i): size = i % 2 == 0 ? CGSize(width: Grip.size * 2, height: Grip.size * 0.5) : CGSize(width: Grip.size * 0.5, height: Grip.size * 2)
            default: break
            }
            let short = min(size.width, size.height)
            l.path = CGPath(roundedRect: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height), cornerWidth: short / 2, cornerHeight: short / 2, transform: nil)
            l.fillColor = .hex(g.kind == .bend ? accent : 0xFFFFFF); l.strokeColor = .hex(g.kind == .bend ? 0xFFFFFF : accent); l.lineWidth = 1.5
            l.shadowColor = CGColor(gray: 0, alpha: 1); l.shadowOpacity = 0.25; l.shadowRadius = 1.5; l.shadowOffset = CGSize(width: 0, height: 0.5)
            l.position = g.at
            l.setAffineTransform(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
            handles.addSublayer(l)
        }
    }

    // MARK: A rough shape becoming clean

    private struct Morph { var clean: Mark, layers: [CALayer] }

    /// The line itself moves into place, so it is clear what became what.
    func snap(_ drawn: Mark, _ clean: Mark) {
        let count = 96, from = ShapeGuess.evenly(MarkShape.calm(drawn.points), count)
        var to = ShapeGuess.evenly(MarkShape.way(clean), count)
        guard moves, from.count == count, to.count == count else { return }
        if clean.kind == .box || clean.kind == .oval {
            // Starts where the hand did, and goes the same way around.
            let ring = Array(to.dropLast()), turns = [ring, ring.reversed()].flatMap { way in
                let start = way.indices.min { way[$0].distance(to: from[0]) < way[$1].distance(to: from[0]) }!
                return [Array(way[start...]) + Array(way[...start])]
            }
            to = turns.min { a, b in zip(a, from).reduce(0) { $0 + $1.0.distance(to: $1.1) } < zip(b, from).reduce(0) { $0 + $1.0.distance(to: $1.1) } }!
        } else if clean.kind == .arrow {
            // The head was drawn in the same go. It folds into the tip as the clean one appears.
            let tip = ShapeGuess.tip(from)
            to = from.indices.map { MarkShape.along(clean, min(Double($0) / Double(max(tip, 1)), 1)) }
        }
        func path(_ p: [CGPoint]) -> CGPath { let path = CGMutablePath(); path.addLines(between: p); return path }
        let line = clean.width.line * clean.unit, layers = [(clean.color.edge, line + 2.4 * clean.unit), (clean.color.hex, line)].map { color, width in
            let l = StillShape()
            l.fillColor = nil; l.strokeColor = .hex(color); l.lineWidth = width; l.lineCap = .round; l.lineJoin = .round; l.path = path(to); l.zPosition = 1e6
            let move = CASpringAnimation(keyPath: "path")
            move.fromValue = path(from); move.toValue = path(to)
            move.stiffness = 700; move.damping = 44; move.duration = 0.3
            l.add(move, forKey: nil); marks.addSublayer(l)
            return l
        }
        endMorph()
        morph = Morph(clean: clean, layers: layers)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(280))
            if self?.morph?.layers.first === layers.first { self?.endMorph() }
        }
    }
    private func endMorph() {
        guard let was = morph else { return }
        morph = nil
        was.layers.forEach { $0.removeFromSuperlayer() }
        drawn[was.clean.id]?.layer.isHidden = false
    }
}

/// Layers that go where they are put, without the system's own fades.
class Still: CALayer { override func action(forKey event: String) -> CAAction? { nil } }
class StillShape: CAShapeLayer { override func action(forKey event: String) -> CAAction? { nil } }
