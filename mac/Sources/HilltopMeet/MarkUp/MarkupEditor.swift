import CoreGraphics
import Foundation
import Observation

/// One picture being marked up. It holds the marks, the tool in hand and what can be undone, and knows what a press means.
/// It stores and sends nothing: whoever opened it watches `markup`.
@MainActor @Observable public final class MarkupEditor {
    public private(set) var markup: Markup
    /// Pixels in the picture, which may be more than in `picture`.
    public let size: CGSize
    @ObservationIgnored let picture: CGImage
    /// The first number to use. The next picture in the same message carries on.
    public var firstNumber = 1 { didSet { if firstNumber != oldValue { redraw() } } }

    public private(set) var tool = MarkTool.pen
    /// What Shape draws. Choosing Shape again switches it.
    public private(set) var shape = Mark.Kind.box
    public private(set) var chosen: Mark.ID?
    /// A finger or pointer is making or moving something.
    public private(set) var isDrawing = false
    /// Words are being written on the picture, and every key belongs to them.
    public var isTyping: Bool { typing != nil }
    private(set) var typing: Mark.ID?

    private var past: [Markup] = []
    private var future: [Markup] = []
    private var inkColor = MarkColor.red
    private var inkWidth = MarkWidth.medium
    private var before = MarkTool.pen
    /// Several small nudges are one thing to undo.
    @ObservationIgnored private var nudged: Nudged?
    private enum Nudged: Equatable { case crop, mark(Mark.ID) }

    // What the hand is doing. The canvas draws it at once, and the rest of the app hears when it is done.
    @ObservationIgnored var live: Mark?
    @ObservationIgnored var liveCrop: CGRect?
    @ObservationIgnored private var hand = Hand.away
    var isShaping: Bool { if case .shaping = hand { true } else { false } }
    @ObservationIgnored private var stillness: Task<Void, Never>?
    @ObservationIgnored var redraw: () -> Void = {}
    /// A rough shape became a clean one. The canvas shows the change and gives a light tap.
    @ObservationIgnored var snapped: (_ drawn: Mark, _ clean: Mark) -> Void = { _, _ in }
    /// From the tip of an arrow to its handle, in pixels. The canvas knows how large a handle is.
    @ObservationIgnored var beyond = 0.0

    /// Where the picture is in the canvas, zoom included. It changes with every frame of a zoom, so nothing observes it.
    @ObservationIgnored public internal(set) var pictureFrame = CGRect.zero
    /// Makes elements for VoiceOver when it is off, for tests.
    @ObservationIgnored var speaks = false
    /// The part that can be seen now, in pixels.
    @ObservationIgnored var visible: CGRect?

    /// `size` is for a picture that was read smaller than it is.
    public init(picture: CGImage, size: CGSize? = nil, markup: Markup = .init()) {
        self.picture = picture; self.markup = markup
        self.size = size ?? CGSize(width: picture.width, height: picture.height)
    }

    // MARK: What shows

    public var area: CGRect { markup.area(of: size) }
    /// Crop shows all of the picture, and the other tools what is kept of it.
    var shown: CGRect { tool == .crop ? CGRect(origin: .zero, size: size) : area }
    var crop: CGRect { liveCrop ?? area }
    var unit: Double { Mark.unit(for: area.size) }
    public var numbers: [Mark.ID] { markup.numbers }

    /// The marks as they are this moment, with the one in hand.
    var current: [Mark] {
        guard let live else { return markup.marks }
        var all = markup.marks
        if let i = all.firstIndex(where: { $0.id == live.id }) { all[i] = live } else { all.append(live) }
        return all
    }
    func mark(_ id: Mark.ID?) -> Mark? { id.flatMap { id in current.first { $0.id == id } } }

    // MARK: The bar

    public func pick(_ next: MarkTool) {
        cancel(); finishTyping()
        if next == .shape, tool == .shape {
            var held = mark(chosen).flatMap { [.box, .oval].contains($0.kind) ? $0 : nil }
            shape = (held?.kind ?? shape) == .box ? .oval : .box
            held?.kind = shape
            if let held { put(held) }
        } else if next != tool { chosen = nil }
        if next == .crop, tool != .crop { before = tool }
        tool = next
        redraw()
    }

    public func symbol(for tool: MarkTool) -> String {
        switch tool {
        case .pen: "pencil.tip"; case .arrow: "arrow.up.right"; case .shape: shape == .oval ? "circle" : "square"; case .text: "textformat"
        case .number: "1.circle"; case .hide: "rectangle.fill"; case .crop: "crop"
        }
    }

    public var color: MarkColor {
        get { inkColor }
        set { inkColor = newValue; if var m = mark(chosen), m.kind != .hide, m.color != newValue { m.color = newValue; put(m) } }
    }
    public var width: MarkWidth {
        get { inkWidth }
        set { inkWidth = newValue; if var m = mark(chosen), m.kind != .hide, m.width != newValue { m.width = newValue; put(m) } }
    }

    // MARK: Undo

    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }
    public func undo() {
        cancel(); finishTyping()
        guard let last = past.popLast() else { return }
        future.append(markup); show(last)
    }
    public func redo() {
        cancel(); finishTyping()
        guard let next = future.popLast() else { return }
        past.append(markup); show(next)
    }
    private func show(_ next: Markup) {
        markup = next; nudged = nil
        // A drawing isn't held, so the pen can go on over it.
        if mark(chosen).map({ $0.kind == .pen }) ?? true { chosen = nil } else { follow() }
        redraw()
    }

    /// False when there was nothing to change, and then there is nothing to undo either.
    @discardableResult private func change(_ edit: (inout Markup) -> Void) -> Bool {
        var next = markup
        edit(&next)
        guard next != markup else { return false }
        past.append(markup); future = []; markup = next; nudged = nil
        return true
    }
    /// Changes a mark, or adds a new one.
    private func put(_ m: Mark) {
        // A mark being written on changes with its words.
        if live?.id == m.id { live = m } else {
            change { all in if let i = all.marks.firstIndex(where: { $0.id == m.id }) { all.marks[i] = m } else { all.marks.append(m) } }
        }
        redraw()
    }

    // MARK: The chosen mark

    public func choose(_ id: Mark.ID?) {
        guard id != chosen else { return }
        chosen = id; follow(); redraw()
    }
    /// The bar shows what the chosen mark has.
    private func follow() {
        guard let m = mark(chosen), m.kind != .hide else { return }
        inkColor = m.color; inkWidth = m.width
    }
    public func chooseNext(_ by: Int) {
        finishTyping()
        let all = markup.marks
        guard !all.isEmpty else { return }
        let i = all.firstIndex { $0.id == chosen } ?? (by > 0 ? -1 : 0)
        choose(all[((i + by) % all.count + all.count) % all.count].id)
    }
    public func deleteChosen() { if let chosen { delete(chosen) } }
    func delete(_ id: Mark.ID) {
        cancel()
        if typing == id { typing = nil; live = nil }
        if chosen == id { chosen = nil }
        change { $0.marks.removeAll { $0.id == id } }
        redraw()
    }

    /// In steps of about a point on screen. With Crop, it moves the part that is kept.
    public func nudge(_ dx: Double, _ dy: Double) {
        cancel()
        if tool == .crop {
            guard let kept = markup.crop else { return }
            nudge(.crop) { $0.crop = slid(kept, (dx * unit).rounded(.awayFromZero), (dy * unit).rounded(.awayFromZero)) }
        } else if let m = mark(chosen), !isTyping {
            nudge(.mark(m.id)) { all in if let i = all.marks.firstIndex(where: { $0.id == m.id }) { all.marks[i] = moved(m, dx * m.unit, dy * m.unit) } }
        }
    }
    private func nudge(_ what: Nudged, _ edit: (inout Markup) -> Void) {
        let again = nudged == what
        // At the edge nothing moves, and no step was added.
        guard change(edit) else { return }
        if again { past.removeLast() }
        nudged = what
        redraw()
    }

    /// Puts a mark in the middle of what can be seen, for the keyboard and VoiceOver. A pen needs a hand.
    public func place(_ kind: MarkTool) {
        if tool != kind { pick(kind) } else { finishTyping() }
        let room = (visible ?? area).intersection(area), reach = min(room.width, room.height) / 6
        var at = room.middle
        while markup.marks.contains(where: { MarkShape.bounds($0).middle.distance(to: at) < 2 * unit }) { at = at.moved(24 * unit, 24 * unit) }
        switch kind {
        case .pen, .crop: return
        case .arrow: put(new(.arrow, [at.moved(-reach, reach), at.moved(reach, -reach)]))
        case .shape: put(new(shape, [at.moved(-reach, -reach), at.moved(reach, reach)]))
        case .hide: put(new(.hide, [at.moved(-reach, -reach / 2), at.moved(reach, reach / 2)]))
        case .number: put(new(.number, [at]))
        case .text: return write(new(.text, [at.moved(0, -0.85 * inkWidth.text * unit)], text: ""))
        }
        chosen = markup.marks.last?.id
        redraw()
    }

    /// Esc, one step at a time. False when there is nothing left to let go of.
    public func escape() -> Bool {
        if isTyping { finishTyping(); return true }
        if isDrawing { cancel(); return true }
        if tool == .crop { pick(before); return true }
        if chosen != nil { choose(nil); return true }
        return false
    }

    /// Leaves nothing half done: ends the stroke in hand, keeps the words being typed, and goes from Crop back to the tool before it.
    public func settle() {
        lift(); finishTyping()
        if tool == .crop { pick(before) }
    }

    // MARK: Words

    private func new(_ kind: Mark.Kind, _ points: [CGPoint], text: String? = nil) -> Mark { Mark(kind, color: inkColor, width: inkWidth, unit: unit, points: points, text: text) }

    private func write(_ m: Mark) { live = m; chosen = m.id; follow(); typing = m.id; redraw() }
    func type(_ words: String) {
        guard typing != nil, var m = live else { return }
        m.text = words
        // It grows to the left once it reaches the edge.
        let box = MarkShape.bounds(m)
        m.points[0].x = max(min(m.points[0].x, area.maxX - box.width - 4 * m.unit), min(m.points[0].x, area.minX + 4 * m.unit))
        live = m
        redraw()
    }
    /// Words that say nothing are taken away.
    func finishTyping() {
        guard let id = typing, let m = live else { return }
        typing = nil; live = nil
        if (m.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            chosen = nil
            change { $0.marks.removeAll { $0.id == id } }
        } else { put(m) }
        redraw()
    }
    func editText(_ id: Mark.ID) { if let m = mark(id), m.kind == .text { cancel(); finishTyping(); write(m) } }

    // MARK: The hand

    struct Touch: Equatable {
        var at: CGPoint
        var pressure: Double?
        /// Shift is down: level lines, true squares and circles.
        var straight = false
    }
    private enum Hand {
        case away
        /// Down, and not yet a tap or a stroke.
        case resting(Touch, on: Mark.ID?)
        case drawing(from: CGPoint, still: CGPoint)
        case moving(Mark, from: CGPoint)
        case shaping(Mark, Grip, off: CGPoint)
        case snapped(drawn: Mark, clean: Mark, from: CGPoint)
        case cropping(CGRect, Grip?, from: CGPoint)
        case spent
    }

    /// `reach` is how close counts as on something: more for a finger than for a pointer. In pixels, as is everything here.
    func press(_ t: Touch, reach: Double) {
        cancel()
        self.reach = reach
        if isTyping { finishTyping(); hand = .spent; return }
        if tool == .crop {
            let grip = Grip.nearest(to: t.at, in: Grip.around(crop, edges: true), within: reach)
            hand = .cropping(crop, grip, from: t.at); isDrawing = true
            return
        }
        if let m = mark(chosen), let grip = Grip.nearest(to: t.at, in: Grip.all(m, beyond: beyond), within: reach) {
            let held = grip.kind == .end ? m.points[1] : grip.at
            hand = .shaping(m, grip, off: CGPoint(x: held.x - t.at.x, y: held.y - t.at.y)); isDrawing = true
            return
        }
        guard shown.insetBy(dx: -reach, dy: -reach).contains(t.at) else { hand = .spent; return }
        let on = MarkShape.hit(markup.marks, t.at, reach: reach * 0.6, chosen: chosen)
        if let on, let m = mark(on), tool != .pen || on == chosen {
            hand = .moving(m, from: t.at); isDrawing = true
            if on == chosen || tool == .text && m.kind == .text { tapped = on }
            choose(on)
            return
        }
        if tool == .number {
            let m = new(.number, [area.holding(t.at)])
            live = m; chosen = m.id; hand = .moving(m, from: t.at); isDrawing = true
            return redraw()
        }
        hand = .resting(t, on: on); isDrawing = true
    }
    @ObservationIgnored private var reach = 8.0
    /// Pressed while it was already chosen, so letting go without moving means something more.
    @ObservationIgnored private var tapped: Mark.ID?

    func drag(_ touches: [Touch]) { for t in touches { drag(t) }; if !touches.isEmpty { redraw() } }

    private func drag(_ t: Touch) {
        let slop = reach * 0.3
        switch hand {
        case .away, .spent: return
        case .resting(let first, _):
            guard first.at.distance(to: t.at) > slop else { return }
            chosen = nil
            switch tool {
            case .pen:
                live = new(.pen, [first.at])
                if let p = first.pressure { live?.pressure = [p] }
            case .arrow: live = new(.arrow, [first.at, t.at])
            case .shape: live = new(shape, [first.at, t.at])
            case .hide: live = new(.hide, [first.at, t.at])
            case .text, .number, .crop: return
            }
            hand = .drawing(from: first.at, still: first.at)
            drag(t)
        case .drawing(let from, let still):
            guard var m = live else { return }
            if m.kind == .pen {
                guard let last = m.points.last, last.distance(to: t.at) > 0.6 * m.unit else { return }
                m.points.append(t.at)
                if let p = t.pressure { m.pressure?.append(p) } else { m.pressure = nil }
                if still.distance(to: t.at) > slop { hand = .drawing(from: from, still: t.at); waitForStillness() }
            } else { m.points = [from, t.straight ? (m.kind == .arrow ? from.level(with: t.at) : from.square(to: t.at)) : t.at] }
            live = m
        case .moving(let m, let from):
            guard live?.id == m.id || from.distance(to: t.at) > slop else { return }
            tapped = nil
            live = moved(m, t.at.x - from.x, t.at.y - from.y)
        case .shaping(let m, let grip, let off):
            live = grip.shaped(m, to: t.at.moved(off.x, off.y), straight: t.straight)
        case .snapped(_, let clean, let from):
            guard live != clean || from.distance(to: t.at) > 2 * slop else { return }
            live = stretched(clean, from: from, to: t.at)
        case .cropping(let was, let grip, let from): cropped(was, grip, from, t)
        }
    }

    func lift() {
        stillness?.cancel()
        let was = hand
        hand = .away; isDrawing = false
        defer { live = typing == nil ? nil : live; liveCrop = nil; tapped = nil; redraw() }
        switch was {
        case .away, .spent: return
        case .resting(let t, let on):
            if let on { chosen = on; follow(); return }
            if tool == .text { return write(new(.text, [t.at.moved(-0.46 * inkWidth.text * unit, -0.85 * inkWidth.text * unit)], text: "")) }
            if chosen != nil { chosen = nil; return }
            if tool == .pen { put(new(.pen, [t.at])) }
        case .drawing:
            guard let m = live else { return }
            live = nil
            if m.kind == .pen { return put(m) }
            guard m.points[0].distance(to: m.points[1]) > 8 * m.unit else { return }
            put(m); chosen = m.id
        case .moving(let m, _):
            if let tapped, m.kind == .text { return editText(tapped) }
            guard let made = live else { return }
            live = nil; put(made); follow()
        case .shaping:
            guard let made = live else { return }
            live = nil; put(made)
        case .snapped(let drawn, _, _):
            guard let made = live else { return }
            // Two steps, so that undo gives back what was drawn.
            live = nil; put(drawn); put(made); chosen = made.id
        case .cropping:
            guard let made = liveCrop else { return }
            let whole = CGRect(origin: .zero, size: size), kept = made.integral.intersection(whole)
            change { $0.crop = kept == whole ? nil : kept }
        }
    }

    /// A second finger came down, or the system took over. Early on, that means moving the picture. What is clearly a stroke by then is kept.
    func interrupt() {
        switch hand {
        case .drawing, .snapped:
            let way = live.map(MarkShape.way) ?? []
            if zip(way, way.dropFirst()).reduce(0, { $0 + $1.0.distance(to: $1.1) }) > 2 * reach { return lift() }
        default: break
        }
        cancel()
    }

    /// Takes back what is in hand.
    func cancel() {
        stillness?.cancel()
        guard case .away = hand else {
            if case .moving(let m, _) = hand, markup.marks.first(where: { $0.id == m.id }) == nil { chosen = nil }
            hand = .away; live = nil; liveCrop = nil; tapped = nil; isDrawing = false
            return redraw()
        }
    }

    private func waitForStillness() {
        stillness?.cancel()
        stillness = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { self?.heldStill() }
        }
    }
    /// The end of a stroke, held for a moment. A rough shape becomes a clean one, and stays in hand to be stretched.
    func heldStill() {
        guard case .drawing = hand, let drawn = live, let clean = ShapeGuess.clean(drawn), let from = drawn.points.last else { return }
        live = clean; hand = .snapped(drawn: drawn, clean: clean, from: from)
        snapped(drawn, clean)
        redraw()
    }

    private func stretched(_ m: Mark, from: CGPoint, to: CGPoint) -> Mark {
        var m = m
        if m.kind == .line || m.kind == .arrow {
            // A pen that drew an arrow ends beside the tip, so it is the distance that counts.
            m.points[1] = m.points[1].moved(to.x - from.x, to.y - from.y)
        } else {
            let area = CGRect(m.points[0], m.points[1]), middle = area.middle
            let scale = max(middle.distance(to: to) / max(middle.distance(to: from), 1), 0.1)
            m.points = m.points.map { middle.toward($0, scale) }
        }
        return m
    }

    /// Its middle stays on the part that is kept.
    private func moved(_ m: Mark, _ dx: Double, _ dy: Double) -> Mark {
        let middle = MarkShape.bounds(m).middle, to = area.holding(middle.moved(dx, dy))
        var m = m
        m.points = m.points.map { $0.moved(to.x - middle.x, to.y - middle.y) }
        return m
    }

    // MARK: Crop

    private func slid(_ r: CGRect, _ dx: Double, _ dy: Double) -> CGRect {
        // On whole pixels, so that nothing is blurred and it keeps its size.
        CGRect(x: min(max((r.minX + dx).rounded(), 0), size.width - r.width), y: min(max((r.minY + dy).rounded(), 0), size.height - r.height), width: r.width, height: r.height)
    }
    private func cropped(_ was: CGRect, _ grip: Grip?, _ from: CGPoint, _ t: Touch) {
        let whole = CGRect(origin: .zero, size: size), at = whole.holding(t.at)
        if let grip { liveCrop = grip.edges(of: was, to: at, least: min(16 * unit, size.width, size.height)); return }
        if was != whole, was.contains(from) { liveCrop = slid(was, t.at.x - from.x, t.at.y - from.y); return }
        guard from.distance(to: t.at) > 16 * unit else { return }
        let start = whole.holding(from)
        liveCrop = CGRect(start, whole.holding(t.straight ? start.square(to: at) : at))
    }
}
