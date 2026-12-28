#if os(macOS)
import SwiftUI

/// The rows of a conversation, laid out from where you are: up from the end, or out from the message you're reading.
///
/// A row is made when it comes near, and every row on screen has its real height. Heights further away are guesses,
/// and nothing on screen is placed by them. So a new size, a new message or an earlier page is right in one step.
struct TalkList: NSViewRepresentable {
    /// From the oldest to the newest, then whatever belongs at the end.
    let rows: [String]
    /// Rows that can't hold the reader's place, such as a button.
    var loose: Set<String> = []
    /// A few rows start at the top instead of resting on the message box.
    var fromTop = false
    /// More was said after the last row, and comes once you get near it.
    var goesOn = false
    /// When this changes at the end, the rows above make room smoothly.
    var glides: [String] = []
    /// Room at the top where a floating header sits above scrolling messages.
    var topInset: CGFloat = 0
    /// Below this width a message has one button beside it.
    var roomy: CGFloat = 0
    let place: TalkPlace
    let row: (Int) -> TalkLine

    func makeNSView(context: Context) -> TalkScroll {
        let list = TalkScroll()
        place.list = list; list.place = place
        if let start = place.start { list.begin(at: start) }
        return list
    }
    func updateNSView(_ list: TalkScroll, context: Context) {
        if list.surroundings == nil { list.surroundings = context.environment }
        list.update(rows, loose: loose, fromTop: fromTop, goesOn: goesOn, glides: glides, topInset: topInset, roomy: roomy, motion: context.environment.motion, type: context.environment.macType, line: row)
    }
    /// It fills the space there is. Otherwise SwiftUI asks AppKit, which goes through every row to find out.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TalkScroll, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions(by: .zero) }
    static func dismantleNSView(_ list: TalkScroll, coordinator: ()) { list.empty() }
}

/// Goes behind a list and tells its rows when something around them changes, such as the theme. SwiftUI brings this up to date
/// then and at no other time, so a new message doesn't have every row look around again.
struct Surroundings: NSViewRepresentable {
    @Environment(\.self) private var all
    let place: TalkPlace
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { place.list?.surroundings = all }
}

/// Where someone is in a conversation, and the ways to take them somewhere else.
@MainActor @Observable final class TalkPlace {
    fileprivate(set) var atEnd: Bool
    /// The first message, or a thread's first reply, when there are less than two windows left above. The next page comes in before you get there.
    fileprivate(set) var nearStart: String?
    /// The same for the last message, when more was said after it.
    fileprivate(set) var nearEnd: String?
    /// Nil until the list has been laid out.
    fileprivate(set) var underHeader: Bool?
    @ObservationIgnored fileprivate weak var list: TalkScroll?
    /// Where to begin, and who to tell where someone is reading. Nil is the end.
    @ObservationIgnored fileprivate let start: ChatStore.Reading?
    @ObservationIgnored fileprivate let reads: (ChatStore.Reading?) -> Void
    init(start: ChatStore.Reading? = nil, reads: @escaping (ChatStore.Reading?) -> Void = { _ in }) { self.start = start; self.reads = reads; atEnd = start == nil }
    func toEnd() { list?.toEnd() }
    /// `words` is how far into its row a message has them.
    func lift(_ id: String, from: CGPoint, words: CGFloat) { list?.lift(id, from: from, words: words) }
    func go(to message: ChatStore.Reading) { list?.go(to: message) }
    /// Goes to a message that isn't on screen.
    func show(_ id: String) { if list?.shows(id) == false { list?.go(to: .init(message: id, at: 120)) } }
    func turn(_ page: ChatStore.Turn) { list?.turn(page) }
}

/// One row in a view of its own, with everything the conversation knows about its surroundings.
struct TalkRow: View {
    let line: TalkLine
    let environment: EnvironmentValues
    var grew: (CGFloat) -> Void = { _ in }
    var sight: Sight?, narrow = false
    var opensDown: OpensDown?
    var landed: @MainActor (CGFloat) -> Void = { _ in }
    var body: some View {
        line
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { grew($0) }
            .coordinateSpace(.named(Landed.row))
            .onPreferenceChange(Landed.Place.self) { [landed] place in if let place { MainActor.assumeIsolated { landed(place.down) } } }
            .frame(maxHeight: .infinity, alignment: .top)
            .transformEnvironment(\.self) { own in
                // Whether anyone listens is for each view to say. With the conversation's answer, the row would be silent.
                let spoken = own.accessibilityEnabled
                own = environment; own.accessibilityEnabled = spoken; own.sight = sight; own.narrow = narrow; own.opensDown = opensDown
            }
    }
}

final class TalkScroll: NSScrollView {
    /// Every step of scrolling comes by here first, so a row is there before it shows.
    override class var isCompatibleWithResponsiveScrolling: Bool { false }
    /// Code and wide tables scroll sideways by themselves. Up and down over them is for the conversation.
    override func wantsForwardedScrollEvents(for axis: NSEvent.GestureAxis) -> Bool { axis == .vertical }

    @MainActor private final class Made {
        let host: NSHostingController<TalkRow>
        /// What its height was measured for. Nil once what it shows has changed.
        var width: CGFloat?
        private let sight = Sight()
        init(_ row: TalkRow) { host = NSHostingController(rootView: row); host.sizingOptions = []; host.safeAreaRegions = []; show(row) }
        func show(_ row: TalkRow) { var row = row; row.sight = sight; host.rootView = row }
        var line: TalkLine { host.rootView.line }
        func see(_ below: CGFloat) { if sight.below != below { sight.below = below } }
    }
    private final class Page: NSView {
        override var isFlipped: Bool { true }
        private var spoken: [Spoken] = []
        /// Rows are made in any order, and read from top to bottom. A message speaks for itself, with no group around it.
        override func accessibilityChildren() -> [Any]? {
            spoken = subviews.sorted { $0.frame.minY < $1.frame.minY }.flatMap { row in
                (row.accessibilityChildren() as? [NSObject] ?? []).map { child in spoken.first { $0.says === child } ?? Spoken(child, in: row) }
            }
            return spoken
        }
        /// VoiceOver goes to what says that it is focused.
        func speak(_ row: NSView) {
            guard NSWorkspace.shared.isVoiceOverEnabled, let it = (accessibilityChildren() as? [Spoken])?.first(where: { $0.isIn(row) }) else { return }
            NSAccessibility.post(element: it, notification: .focusedUIElementChanged)
        }
        override func accessibilityHitTest(_ point: NSPoint) -> Any? {
            (accessibilityChildren() as? [Spoken])?.first { $0.accessibilityFrame().contains(point) } ?? super.accessibilityHitTest(point)
        }
    }

    fileprivate weak var place: TalkPlace?
    let edges = ListEdges()
    private let page = Page()
    private var ids: [String] = [], index: [String: Int] = [:], loose: Set<String> = []
    /// Real for rows that are made and measured for this width. Otherwise what they were, or what messages usually are.
    private var heights: [CGFloat] = []
    private var measured: Set<String> = [], usual = CGFloat(80)
    /// Where each row starts in the document. These numbers only mean something next to each other: the document grows up as well as down.
    private var tops: [CGFloat] = []
    private var made: [String: Made] = [:]
    /// Rows came or went since VoiceOver was last told.
    private var others = false
    private var line: ((Int) -> TalkLine)?
    fileprivate var surroundings: EnvironmentValues? { didSet { surroundings?.listEdges = edges; showAll() } }
    private var fromTop = false, goesOn = false, motion = Motion(reduced: true), glides: [String] = []

    /// What is showing, as of the last layout.
    private var top = CGFloat.zero, room = CGSize.zero, topInset = CGFloat.zero
    private var atEnd = true { didSet { if atEnd != oldValue { tell() } } }
    private var nearStart: String? { didSet { if nearStart != oldValue { tellStart() } } }
    private var nearEnd: String? { didSet { if nearEnd != oldValue { tellStart() } } }
    /// Where to begin, until there are messages.
    private var begins: ChatStore.Reading?
    /// Where it has just begun. The row hasn't been measured here, and was another height then if the text or the width was another size.
    private var began: ChatStore.Reading?
    private var underHeader: Bool? { didSet { if underHeader != oldValue { tellHeader() } } }
    /// The message someone is reading, and how far down it starts. Less than nothing when some of it has gone by.
    private var reading: (id: String, down: CGFloat)?
    /// What came before that message has changed, and with it maybe its name or date. Its words stay, so it is held by its foot.
    private var byFoot = false
    private var arranging = false
    /// Pulled past an end, which comes back by itself.
    private var pulled = false
    /// The way to the end, from this far above it.
    private var glide: (from: CGFloat, speed: Double, since: CFTimeInterval)?
    /// Your own words on their way from the message box, each from there to wherever its row is by then.
    private var lifts: [String: (from: CGPoint, words: CGFloat, since: CFTimeInterval?)] = [:]
    /// Until when an emoji can be on its way from beside a message, which may be over the message box.
    private var flights: CFTimeInterval = 0
    private let below = CALayer()
    private var link: CADisplayLink?
    private var type = MacType(), reflow = false
    private var roomy = CGFloat.zero, narrow = false
    private var resized = ContinuousClock.now

    init() {
        super.init(frame: .zero)
        drawsBackground = false; borderType = .noBorder; automaticallyAdjustsContentInsets = false
        hasVerticalScroller = true; autohidesScrollers = true; horizontalScrollElasticity = .none
        documentView = page
        edges.frame = { [weak self] in
            guard let self, let content = window?.contentView else { return nil }
            var frame = content.convert(bounds, from: self)
            if topInset > 0 {
                if content.isFlipped { frame.origin.y += topInset }
                frame.size.height = max(0, frame.size.height - topInset)
            }
            return frame
        }
        edges.flight = { [weak self] id, place in
            guard let self, made[id] != nil, let window, let content = window.contentView else { return nil }
            flights = CACurrentMediaTime() + 1; footStays = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak self] in self?.needsLayout = true }
            return content.convert(window.convertPoint(fromScreen: place), from: nil)
        }
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: contentView)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: What is in it

    fileprivate func begin(at start: ChatStore.Reading) { begins = start; atEnd = false }
    /// To a message, which may come with the next update.
    fileprivate func go(to message: ChatStore.Reading) {
        stopGliding(); glideFrom = nil; opening = nil; opened = nil; atEnd = false; byFoot = false; going = message.message; speaks = message.message
        if index[message.message] != nil { begins = nil; reading = (message.message, message.at); began = nil } else { begins = message }
        needsLayout = true
    }
    fileprivate func shows(_ id: String) -> Bool { index[id].map { $0 < tops.count && tops[$0] < top + room.height - 40 && tops[$0] + heights[$0] > top + topInset + 40 } ?? true }
    /// The message someone went to, until they scroll, and the one VoiceOver has still to go to.
    private var going: String?, speaks: String?
    /// What they were looking for is this far down in it. When the beginning of a tall message shows, that may not.
    private func landed(_ id: String, _ down: CGFloat) {
        guard going == id, !atEnd, let r = reading, r.id == id, r.down + down > room.height - 60 else { return }
        reading = (id, room.height * 0.4 - down)
        needsLayout = true
    }
    func update(_ new: [String], loose: Set<String>, fromTop: Bool, goesOn: Bool = false, glides: [String], topInset: CGFloat = 0, roomy: CGFloat = 0, motion: Motion, type: MacType, line: @escaping (Int) -> TalkLine) {
        self.loose = loose; self.fromTop = fromTop; self.goesOn = goesOn; self.motion = motion; self.line = line; self.roomy = roomy
        if self.topInset != topInset {
            self.topInset = topInset
            scrollerInsets = NSEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
        }
        if self.type != type {
            self.type = type
            measured.removeAll()
            reflow = true
        }
        let was = ids, wasTops = tops, wasHeights = heights
        /// The first row that is another, or shows something else that makes room smoothly.
        var changed = glides != self.glides ? was.count - 1 : .max
        if changed != .max { footStays = false }
        if new != was {
            let known = Dictionary(zip(was, heights)) { a, _ in a }
            let next = Dictionary(new.enumerated().map { ($1, $0) }) { a, _ in a }
            if let r = reading, let i = index[r.id] {
                // Someone who was reading a message that is gone stays with the next one.
                if opening == r.id, next[r.id] != nil {
                    // It grows down from its top, whatever comes in above or below it.
                } else if fromTop, i + 1 < min(was.count, tops.count), let at = next[r.id], let after = next[was[i + 1]], after > at + 1, after < new.count - 1 {
                    // Earlier replies come in under the message that started the thread. The replies that show stay, and not what the others come after.
                    // One that fills the window stays itself, and so does one you have just opened.
                    if opened != r.id, tops[i + 1] - top < room.height { hold(was[i + 1]); byFoot = true }
                } else if let stays = was[i...].first(where: { next[$0] != nil && !loose.contains($0) }) ?? was[..<i].last(where: { next[$0] != nil }) {
                    if stays != r.id { hold(stays) } else if i > 0 ? next[was[i - 1]] != next[r.id]! - 1 : next[r.id]! > 0 { byFoot = true }
                } else { reading = nil; atEnd = true }
            }
            if changed != .max { changed = zip(was, new).enumerated().first { $1.0 != $1.1 }?.offset ?? min(was.count, new.count) }
            ids = new; index = next; measured.formIntersection(new); heights = new.map { measured.contains($0) ? known[$0]! : usual }
            for id in made.keys where next[id] == nil { unmake(id) }
            if let start = begins, new.contains(where: { !loose.contains($0) }) {
                begins = nil
                if next[start.message] != nil { reading = (start.message, start.at); began = start } else { atEnd = true }
            }
            spread()
        }
        for (id, one) in made { if reflow { one.width = nil }; let i = index[id]!; let now = line(i).what
            if now != one.line.what {
                var reacted = false
                if case .message(let a) = one.line.what, case .message(let b) = now, a.message.reactions != b.message.reactions || a.message.question != b.message.question { changed = min(changed, i); footStays = true; reacted = true }
                one.width = nil; one.show(row(i))
                // Asked for its height first, it would be done moving before it began. With room to spare, its words stay where they are.
                if reacted { one.host.view.frame.size.height += 200; one.host.view.layoutSubtreeIfNeeded() }
            }
        }
        // The one above it stays the same, and shows how far everything has to go.
        if changed != .max, changed > 0, changed <= wasTops.count, atEnd, glideFrom == nil { glideFrom = (was[changed - 1], wasTops[changed - 1] + wasHeights[changed - 1] - top) }
        self.glides = glides
        needsLayout = true
    }
    /// Where a row ended on screen before the ones after it changed.
    private var glideFrom: (id: String, foot: CGFloat)?
    /// Room is made above what comes after the last message, which is where it will be already.
    private var footStays = false

    private func showAll() { for (id, one) in made { one.show(row(index[id]!)) } }
    private func row(_ i: Int) -> TalkRow {
        let id = ids[i]
        var row = TalkRow(line: line!(i), environment: surroundings!)
        row.narrow = narrow
        row.grew = { [weak self] height in self?.grew(id, height) }
        row.landed = { [weak self] down in self?.landed(id, down) }
        row.opensDown = .init(row: id) { [weak self] change in self?.openDown(id, change) }
        return row
    }
    /// Something in a row changed its height without the conversation knowing.
    private func grew(_ id: String, _ height: CGFloat) {
        guard let one = made[id], let width = one.width, width == contentView.bounds.width, let i = index[id], abs(whole(height) - heights[i]) > 0.5 else { return }
        one.width = nil; needsLayout = true
    }
    /// Someone asked for more of this row. It grows down from where it is, also at the end of a chat. SwiftUI may take a moment to draw it, and nothing else moves until then.
    private var opening: String?
    /// The same row, until you scroll.
    private var opened: String?
    func openDown(_ id: String, _ change: () -> Void) {
        change()
        guard let i = index[id], i < tops.count, let one = made[id] else { return }
        stopGliding(); glideFrom = nil
        atEnd = false; reading = (id, tops[i] - top); one.width = nil; opening = id; opened = id
        needsLayout = true
    }
    private func unmake(_ id: String) { made.removeValue(forKey: id)?.host.view.removeFromSuperview(); others = true }
    func empty() { place = nil; glide = nil; lifts = [:]; rest(); for id in Array(made.keys) { unmake(id) } }

    /// Makes the row if it has to, and gives it its real height.
    private func measure(_ i: Int, _ width: CGFloat) {
        let one = made[ids[i]] ?? { let one = Made(row(i)); made[ids[i]] = one; others = true; page.addSubview(one.host.view); return one }()
        guard one.width != width else { return }
        one.width = width; measured.insert(ids[i]); measurements += 1
        let height = whole(one.host.sizeThatFits(in: NSSize(width: width, height: 0)).height)
        if opening == ids[i], height != heights[i] { opening = nil }
        heights[i] = height
    }
    private func whole(_ height: CGFloat) -> CGFloat { let scale = window?.backingScaleFactor ?? 2; return (height * scale).rounded(.up) / scale }
    private func snap(_ offset: CGFloat) -> CGFloat { let scale = window?.backingScaleFactor ?? 2; return (offset * scale).rounded() / scale }

    // MARK: Where it is

    /// Gives every row its place next to one that keeps its own.
    private func spread(from base: Int, at y: CGFloat) {
        if tops.count != heights.count { tops = heights }
        tops[base] = y
        var up = y; for i in stride(from: base - 1, through: 0, by: -1) { up -= heights[i]; tops[i] = up }
        var down = y; for i in base..<heights.count { tops[i] = down; down += heights[i] }
    }
    /// The same, with the row that should stay.
    private func spread() {
        guard !ids.isEmpty else { tops = []; return }
        let (base, y) = held()
        spread(from: base, at: y)
    }
    /// The row that stays where it is, and where that is.
    private func held() -> (row: Int, y: CGFloat) {
        if !atEnd, let r = reading, let i = index[r.id] { return (i, top + snap(r.down)) }
        return (ids.count - 1, top + room.height - heights[ids.count - 1])
    }
    /// How often a row has been measured, for tests.
    private(set) var measurements = 0
    /// The rows that are made, for tests.
    var rowFrames: [String: NSRect] { made.mapValues(\.host.view.frame) }
    private var start: CGFloat { tops.first ?? 0 }
    private var end: CGFloat { (tops.last ?? 0) + (heights.last ?? 0) }

    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); needsLayout = true }
    override func tile() { super.tile(); if !arranging { needsLayout = true } }
    override func layout() {
        super.layout()
        arrange()
        // A scroll bar that always shows comes and goes with the height, and takes some of the width.
        if contentView.bounds.size != room { arrange() }
    }

    /// Someone scrolled. A new size moves what is showing too, and the layout that follows takes care of that.
    @objc private func moved() {
        guard !arranging, !ids.isEmpty, contentView.bounds.size == room, contentView.bounds.minY != top else { return }
        stopGliding(); opening = nil; opened = nil; going = nil
        arrange(scrolled: true)
    }

    private func arrange(scrolled: Bool = false) {
        guard !arranging, !ids.isEmpty, contentView.bounds.width > 0, contentView.bounds.height > 0 else { return }
        arranging = true; defer { arranging = false }
        let size = contentView.bounds.size, count = ids.count
        if reflow || size.width != room.width { resized = .now }
        defer { reflow = false }
        if narrow != (size.width < roomy) {
            narrow.toggle()
            for one in made.values { one.width = nil }
            showAll()
        }

        var base: Int, y: CGFloat
        pulled = false
        let was = room
        if tops.count != count { room = size; spread() }
        if scrolled {
            let from = page.frame.minY, to = page.frame.maxY
            top = contentView.bounds.minY
            pulled = top < from - 0.01 || top + size.height > to + 0.01
            let shown = (0..<count).filter { tops[$0] < top + size.height && tops[$0] + heights[$0] > top }
            base = shown.first { made[ids[$0]] != nil } ?? shown.first ?? (top < from ? 0 : count - 1)
            y = tops[base]
        } else {
            base = held().row
            let before = began?.height ?? heights[base], wraps = began.map { $0.width != size.width || $0.text != type.scale } ?? (reflow || size.width != room.width)
            began = nil
            measure(base, size.width)
            if !atEnd, let r = reading {
                // When a message wraps differently, hold the same fraction of it at the top.
                if r.down < 0, wraps || -r.down >= heights[base] { reading!.down *= heights[base] / max(before, 1) }
                else if byFoot { reading!.down += before - heights[base] }
            }
            y = held().y
        }
        byFoot = false
        room = size
        measure(base, size.width)

        // Outward from that row, until everything on screen is real.
        var low = base, high = base, above = y, below = y + heights[base]
        // The message box got smaller meanwhile, or larger. What shows stays, and goes on from there.
        if !scrolled, atEnd, glide != nil, size.height != was.height, abs(size.height - was.height) < size.height / 2 { start(gliding: toGo() - size.height + was.height) }
        var go = !scrolled && atEnd && glideFrom == nil ? toGo() : 0
        if !scrolled, atEnd { top = below - size.height - go }
        func fill() { while true {
            while above > top, low > 0 { low -= 1; measure(low, size.width); above -= heights[low] }
            while below < top + size.height, high < count - 1 { high += 1; measure(high, size.width); below += heights[high] }
            let from = above - heights[..<low].reduce(0, +), to = below + heights[(high + 1)...].reduce(0, +)
            let rests = (to - from < size.height ? (fromTop ? from : to - size.height) : min(max(top + go, from), to - size.height)) - go
            if rests == top || pulled { break }
            top = rests
        } }
        fill()
        if let (id, foot) = glideFrom {
            glideFrom = nil
            if atEnd, !scrolled, !motion.reduced, seen, let i = index[id], i < count {
                let moves = foot - (y + heights[base] - heights[(i + 1)...].reduce(0, +) - top)
                if abs(moves) > 0.5 { start(gliding: min(max(moves, -size.height), size.height)); go = toGo(); top -= go; fill() } else { glide = nil }
            }
        }
        spread(from: base, at: y)

        let edge = NSRect(x: 0, y: top - size.height, width: size.width, height: size.height * 3)
        for (id, one) in made {
            let i = index[id]!
            var frame = NSRect(x: 0, y: tops[i], width: one.width ?? size.width, height: heights[i])
            if let off = lifted(id, frame.maxY - top) { frame.origin.x += off.x; frame.origin.y += off.y }
            // What comes after them is where it will be, and lets them in above it.
            else if footStays, id == ids.last, loose.contains(id) { frame.origin.y -= go }
            if frame.intersects(edge) { if one.host.view.frame != frame { one.host.view.frame = frame } } else { unmake(id) }
            // From a little before its last line reaches the edge, and no higher than its first.
            one.see(heights[i] > size.height - topInset ? min(max(0, frame.maxY - top - size.height + 8), heights[i] - 60) : 0)
        }
        // AppKit springs back to the document bounds. Keep a short chat’s spare space above
        // its messages (below for a thread), even while the clip is pulled past either edge.
        let from = fromTop ? start : min(start, end - size.height)
        // When something went, there is still nothing in its place for a moment.
        let all = NSRect(x: 0, y: from, width: size.width, height: max(size.height, end - start) + max(0, -go))
        if page.frame != all { page.frame = all; page.setBoundsOrigin(all.origin) }
        if contentView.bounds.minY != top { contentView.setBoundsOrigin(NSPoint(x: 0, y: top)) }
        reflectScrolledClipView(contentView)

        if glide == nil, begins == nil, opening == nil { atEnd = !goesOn && end - size.height - top <= 2 }
        // In a long message that started a thread, the replies are still to come. They wait until you get to them.
        let first = ids.indices.lazy.filter { [loose, ids] in !loose.contains(ids[$0]) }.dropFirst(fromTop ? 1 : 0).first
        nearStart = first.flatMap { begins == nil && top - tops[$0] < size.height * 2 && tops[$0] - top < size.height && (opened.flatMap { index[$0] } ?? .max) >= $0 ? ids[$0] : nil }
        nearEnd = goesOn && begins == nil && end - top - size.height < size.height * 2 ? ids.last { !loose.contains($0) } : nil
        underHeader = topInset > 0 && ids.indices.contains { ids[$0] != "top" && ids[$0] != "end" && tops[$0] < top + topInset - 1 }
        if scrolled || reading == nil { read() }
        if begins == nil { place?.reads(atEnd ? nil : reading.map { .init(message: $0.id, at: $0.down, height: index[$0.id].map { heights[$0] } ?? 0, width: size.width, text: type.scale) }) }
        if others { others = false; NSAccessibility.post(element: page, notification: .layoutChanged) }
        if let id = speaks, let row = made[id]?.host.view {
            speaks = nil
            // Once the list of results or the panel beside it has settled.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self, weak row] in if let self, let row { page.speak(row) } }
        }
        opens()
        lookAhead()
    }

    /// The first message that starts on screen is the one being read, unless one before it fills most of the window.
    private func read() {
        let shown = ids.indices.filter { tops[$0] + heights[$0] > top && tops[$0] < top + room.height && !loose.contains(ids[$0]) }
        guard let first = shown.first else { reading = nil; return }
        if let starts = shown.first(where: { tops[$0] >= top }), tops[starts] - top < room.height / 2 { reading = (ids[starts], tops[starts] - top) }
        else { reading = (ids[first], tops[first] - top) }
    }
    private func hold(_ id: String) { if let i = index[id], i < tops.count { reading = (id, tops[i] - top) } }

    private func tell() { let now = atEnd; DispatchQueue.main.async { [weak self] in if self?.atEnd == now, self?.place?.atEnd != now { self?.place?.atEnd = now } } }
    private func tellStart() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let place else { return }
            if place.nearStart != nearStart { place.nearStart = nearStart }
            if place.nearEnd != nearEnd { place.nearEnd = nearEnd }
        }
    }
    /// The first time at once, so the title has its background in the first picture.
    private func tellHeader() {
        guard place?.underHeader != nil else { place?.underHeader = underHeader; return }
        let now = underHeader; DispatchQueue.main.async { [weak self] in if self?.underHeader == now, self?.place?.underHeader != now { self?.place?.underHeader = now } }
    }

    /// Scrolls as little as it takes to have all of a row on screen, or its beginning.
    fileprivate func show(_ row: NSView) {
        let rests = min(max(row.frame.maxY - room.height, top), row.frame.minY - topInset)
        guard rests != top else { return }
        contentView.setBoundsOrigin(NSPoint(x: 0, y: rests)) // The same as scrolling there.
    }

    // MARK: Rows about to be needed

    private var looking = false
    private func lookAhead() {
        guard !looking else { return }
        looking = true
        RunLoop.main.perform(inModes: [.common]) { [weak self] in MainActor.assumeIsolated { self?.look() } }
    }
    /// Makes the rows just out of sight, a few at a time, so scrolling finds them ready. Not while the size is changing.
    private func look() {
        looking = false
        guard window != nil, !pulled, !ids.isEmpty, tops.count == ids.count, room == contentView.bounds.size else { return }
        if .now - resized < .milliseconds(150) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.lookAhead() }; return }
        let ahead = room.height / 2, began = ContinuousClock.now
        let near = ids.indices.filter { tops[$0] < top + room.height + ahead && tops[$0] + heights[$0] > top - ahead && made[ids[$0]]?.width != room.width }
        guard !near.isEmpty else { return guess() }
        for i in near.sorted(by: { abs(tops[$0] - top) < abs(tops[$1] - top) }) where .now - began < .milliseconds(4) { measure(i, room.width) }
        arrange()
    }

    /// Once things are calm, the scroll bar goes by the messages measured so far.
    private func guess() {
        let known = ids.indices.filter { measured.contains(ids[$0]) && !loose.contains(ids[$0]) }
        let now = whole(known.map { heights[$0] }.reduce(0, +) / CGFloat(max(known.count, 1)))
        guard !known.isEmpty, abs(now - usual) > usual / 10 else { return }
        usual = now
        for i in ids.indices where !measured.contains(ids[i]) { heights[i] = usual }
        arrange()
    }

    // MARK: To the end

    /// From the keyboard, as in any page of text. A little of what you saw stays in sight, below the title.
    func turn(_ page: ChatStore.Turn) {
        verticalPageScroll = topInset + 40
        switch page {
        case .up: pageUp(nil)
        case .down: pageDown(nil)
        case .start: contentView.scroll(to: NSPoint(x: 0, y: start))
        case .end: toEnd()
        }
    }
    func toEnd() {
        guard !ids.isEmpty else { return }
        // From what shows now, at most a window away.
        if !atEnd, glideFrom == nil, let i = ids.indices.last(where: { $0 < tops.count && tops[$0] < top + room.height && !loose.contains(ids[$0]) }) { glideFrom = (ids[i], tops[i] + heights[i] - top) }
        atEnd = true; reading = nil; opening = nil; opened = nil; going = nil
        needsLayout = true
    }
    /// One who sends something else meanwhile, or scrolls, sees it go on from where it is, as fast as it was going.
    private func start(gliding far: CGFloat) {
        var speed = 0.0
        if let glide { speed = glide.from * Motion.glide.velocity(target: 1.0, initialVelocity: glide.speed, time: CACurrentMediaTime() - glide.since) / max(abs(far), 0.5) * (far < 0 ? -1 : 1) }
        glide = abs(far) > 0.5 ? (far, speed, CACurrentMediaTime()) : nil; run()
    }
    private func run() { if link == nil { link = displayLink(target: self, selector: #selector(step)); link?.add(to: .main, forMode: .common) } }
    private func rest() { if glide == nil, lifts.isEmpty { link?.invalidate(); link = nil } }
    /// For tests, which move things in a window that isn't on screen.
    var movesUnseen = false
    private var seen: Bool { movesUnseen || window?.occlusionState.contains(.visible) == true }
    private func stopGliding() { glide = nil; rest() }
    @objc private func step() { needsLayout = true }
    /// How far above the end to be right now.
    private func toGo() -> CGFloat {
        guard let glide else { return 0 }
        let time = CACurrentMediaTime() - glide.since, left = glide.from * (1 - Motion.glide.value(target: 1.0, initialVelocity: glide.speed, time: time))
        if abs(left) < 0.5 && time > 0.1 || time > 1 { stopGliding(); return 0 }
        return snap(left)
    }

    // MARK: From the message box

    func lift(_ id: String, from: CGPoint, words: CGFloat) {
        // The first words in a chat come with the list, before it is in the window.
        guard !motion.reduced, window == nil || seen && index[id] != nil else { return }
        lifts[id] = (from, words, nil); footStays = true
        needsLayout = true
    }
    /// How far a message still is from its row, whose foot is this far down.
    private func lifted(_ id: String, _ foot: CGFloat) -> CGPoint? {
        guard let one = lifts[id], let content = window?.contentView else { return nil }
        let now = CACurrentMediaTime(), left = 1 - Motion.glide.value(target: 1.0, time: now - (one.since ?? now))
        if one.since == nil { lifts[id]!.since = now; run() }
        let from = convert(one.from, from: content)
        guard left > 0.005 else { lifts[id] = nil; return nil }
        return CGPoint(x: snap((from.x - one.words) * left), y: snap((from.y - foot) * left))
    }
    /// Only then does it draw below its edge, over the message box, and nothing else is there.
    private func opens() {
        let under = made.contains { id, one in lifts[id] == nil && one.host.view.frame.maxY > top + room.height + 1 }
        // Sent from further up, your words come with the page, as the rest does.
        if atEnd, under, contentView.clipsToBounds, !lifts.isEmpty { lifts = [:]; needsLayout = true }
        let open = (!lifts.isEmpty || CACurrentMediaTime() < flights) && atEnd && !under
        if contentView.clipsToBounds == open {
            contentView.clipsToBounds = !open; clipsToBounds = !open
            below.backgroundColor = .black; layer?.mask = open ? below : nil
        }
        if open { CATransaction.begin(); CATransaction.setDisableActions(true); below.frame = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height + 400); CATransaction.commit() }
        rest()
    }
}

/// What VoiceOver meets for a message. It is what the message says it is, and can also be scrolled to:
/// SwiftUI offers that only inside its own scroll views, and without it VoiceOver would stop at the last row that is made.
private final class Spoken: NSAccessibilityElement {
    let says: NSObject
    private weak var row: NSView?
    func isIn(_ view: NSView) -> Bool { row === view }
    private static let toVisible = NSAccessibility.Action(rawValue: "AXScrollToVisible")
    init(_ says: NSObject, in row: NSView) { self.says = says; self.row = row }

    private func ask<T>(_ what: String) -> T? { says.responds(to: NSSelectorFromString(what)) ? says.value(forKey: what) as? T : nil }
    override func accessibilityParent() -> Any? { row?.superview }
    override func accessibilityFrame() -> NSRect { ask("accessibilityFrame") ?? .zero }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { ask("accessibilityRole") }
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { ask("accessibilitySubrole") }
    override func accessibilityRoleDescription() -> String? { ask("accessibilityRoleDescription") }
    override func accessibilityLabel() -> String? { ask("accessibilityLabel") }
    override func accessibilityTitle() -> String? { ask("accessibilityTitle") }
    override func accessibilityValue() -> Any? { ask("accessibilityValue") as Any? }
    override func accessibilityHelp() -> String? { ask("accessibilityHelp") }
    override func accessibilityChildren() -> [Any]? { ask("accessibilityChildren") }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? { ask("accessibilityCustomActions") }
    override func isAccessibilityEnabled() -> Bool { ask("isAccessibilityEnabled") ?? true }
    override func accessibilityPerformPress() -> Bool { ask("accessibilityPerformPress") ?? false }
    override func accessibilityPerformShowMenu() -> Bool { ask("accessibilityPerformShowMenu") ?? false }
    override func accessibilityActionNames() -> [NSAccessibility.Action] { (ask("accessibilityActionNames") ?? []) + [Self.toVisible] }
    override func accessibilityPerformAction(_ action: NSAccessibility.Action) {
        if action == Self.toVisible { if let row { (row.enclosingScrollView as? TalkScroll)?.show(row) } }
        else { says.perform(NSSelectorFromString("accessibilityPerformAction:"), with: action) }
    }
}
#endif
