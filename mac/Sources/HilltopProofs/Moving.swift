#if DEBUG
import AppKit
@testable import HilltopMeet
import SwiftUI

/// `HilltopProofs DIR --moving [NAME…]`: strips of what moves, each picture with its time. Movement needs a real window, so a small one shows at the edge of the screen meanwhile.
/// It never takes the keyboard from anyone, and nothing in it is yours.
@MainActor func moving(to out: URL, only: [String]) async throws {
    func wants(_ name: String) -> Bool { only.isEmpty || only.contains(name) }
    func member(_ s: ChatStore, _ name: String) -> Member { s.selected!.members.first { $0.name == name }! }
    let times = [0, 30, 60, 100, 150, 220, 400]

    if wants("send") {
        for (name, words) in [("send", "The corner is in. Try it tonight?"), ("send-lines", "The corner is in.\nTry it tonight?\nI kept the old one too.")] {
            let set = try await Stage(), s = set.store
            s.keep.drafts["kart"] = words
            try await set.settle()
            try await set.film(name, to: out, times) { Task { await s.send() } }
        }
    }
    if wants("long") {
        for (name, times) in [("send-paragraph", 5), ("send-long", 16)] {
            let set = try await Stage(), s = set.store
            s.keep.drafts["kart"] = String(repeating: "Raise the grip to 0.7 and the kart holds the line at full speed. ", count: times)
            try await set.settle()
            try await set.film(name, to: out, [0, 20, 40, 65, 100, 150, 220, 400]) { Task { await s.send() } }
        }
    }
    if wants("first") {
        let set = try await Stage(Sample.source(fresh: true)), s = set.store
        let chat = s.selection!; s.keep.drafts[chat] = "Shall we make the editor first?"
        try await set.settle()
        try await set.film("first", to: out, times) { Task { await s.send() } }
        // Coming back to it, nothing moves.
        s.show("kart"); try await set.settle()
        try await set.film("first-later", to: out, times) { s.show(chat) }
    }
    if wants("picture") {
        let art = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-moving-\(ProcessInfo.processInfo.processIdentifier)")
        try FileManager.default.createDirectory(at: art, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: art) }
        let set = try await Stage(), s = set.store
        s.attach([.file(try Drawings.track("corner.png", 1600, 1000, in: art).url)]); await s.attached()
        s.keep.drafts["kart"] = "The corner from above."
        try await set.settle()
        try await set.film("send-picture", to: out, times) { Task { await s.send() } }
    }
    if wants("three") {
        let set = try await Stage(), s = set.store
        try await set.settle()
        try await set.film("send-three", to: out, [0, 60, 120, 180, 240, 320, 500]) {
            Task { for words in ["One.", "And two.", "That makes three."] { s.keep.drafts["kart"] = words; try? await Task.sleep(for: .milliseconds(40)); await s.send(); try? await Task.sleep(for: .milliseconds(50)) } }
        }
    }
    if wants("away") {
        let set = try await Stage(), s = set.store
        s.keep.drafts["kart"] = "The corner is in.\nTry it tonight?"
        try await set.settle()
        try await set.film("send-and-scroll", to: out, [0, 40, 80, 110, 160, 240, 400]) { Task { await s.send(); for _ in 0..<12 { try? await Task.sleep(for: .milliseconds(12)); set.scroll(up: 6) } } }
        let more = try await Stage()
        try await more.settle(); more.scroll(up: 300); try await more.settle()
        more.store.keep.drafts["kart"] = "The corner is in.\nTry it tonight?"
        try await more.settle()
        try await more.film("send-from-above", to: out, times) { Task { await more.store.send() } }
    }
    if wants("thread") {
        let set = try await Stage(size: NSSize(width: 980, height: 520)), s = set.store
        s.openThread("k1"); s.keep.drafts["kart/k1"] = "The corner is in. Try it tonight?"
        try await set.settle()
        try await set.film("send-thread", to: out, times) { Task { await s.send(in: "k1") } }
    }
    if wants("answer") {
        for (name, who) in [("answer", "Finch"), ("answer-again", "Finch")] {
            let set = try await Stage(), s = set.store
            if name == "answer-again" { try await set.source.say("The tuning is in.", as: member(s, who), in: "kart") }
            try await set.source.expect(replyFrom: member(s, who), in: "kart")
            try await set.settle()
            try await set.film(name, to: out, times) {
                Task { try? await set.source.say("Both corners hold now. I ran each of them twenty times, and the kart stays on the line at full speed.\n\nThe last one was the tire grip.", as: member(s, who), in: "kart") }
            }
        }
    }
    if wants("short") {
        let set = try await Stage(), s = set.store
        try await set.source.expect(replyFrom: member(s, "Finch"), in: "kart"); try await set.settle()
        try await set.film("answer-short", to: out, times) { Task { try? await set.source.say("Both corners hold now.", as: member(s, "Finch"), in: "kart") } }
    }
    if wants("late") {
        // The news comes before the command has answered, and the answer 150 ms later.
        let set = try await Stage(over: "*"), s = set.store, last = s.messages["kart"]!.last(where: \.isTalk)!
        func answers() { Task { try? await Task.sleep(for: .milliseconds(150)); await set.source.hold(false) } }
        s.keep.drafts["kart"] = "The corner is in. Try it tonight?"; try await set.settle()
        await set.source.hold(true)
        try await set.film("late-pick", to: out, times) { s.react("🎉", to: last, from: set.flight(to: last.id, from: CGPoint(x: 700, y: 420))); answers() }
        try await set.settle(); await set.source.hold(true)
        try await set.film("late-send", to: out, times) { Task { await s.send() }; answers() }
    }
    if wants("arrive") {
        let set = try await Stage(), s = set.store
        try await set.settle()
        try await set.film("arrive", to: out, times) { Task { try? await set.source.say("I’ll have the corner by ten.", as: member(s, "Lee"), in: "kart") } }
    }
    if wants("pick") {
        for (name, others) in [("pick", false), ("pick-again", true)] {
            let set = try await Stage(over: "*"), s = set.store, last = s.messages["kart"]!.last(where: \.isTalk)!
            if others { try await set.source.react("🎉", to: last.id, in: "kart", as: member(s, "Robin")) }
            try await set.settle()
            set.click(694, others ? 359 : 385); try await set.settle()
            // A click in the popover needs the whole app in front, so this says the same as one. It would be under the button, but the window is half off the screen.
            let at = CGPoint(x: 694 + 54, y: (others ? 359 : 385) + 51), popover = set.popover(at: CGPoint(x: 694, y: (others ? 359 : 385) + 14))
            try await set.film(name, to: out, [0, 40, 90, 140, 190, 260, 340, 600], over: popover) { s.react("🎉", to: last, from: set.flight(to: last.id, from: at)) }
        }
    }
    if wants("hush") {
        let set = try await Stage(), s = set.store
        s.setPaused("kart", false); try await Task.sleep(for: .milliseconds(200)); await s.load(); try await set.settle()
        try await set.film("hush", to: out, times) { set.click(590, 478) }
    }
    if wants("edit") {
        let set = try await Stage(), s = set.store
        try await set.settle()
        try await set.film("edit", to: out, times) { s.editLast() }
        s.keep.edits["kart"]?.text = "The second one. @Wren, can you update the tuning?"; try await set.settle()
        try await set.film("edit-save", to: out, times) { s.saveEdit(in: "kart") }
    }
    if wants("copy") {
        // Not the clipboard of whoever is at this Mac.
        Clipboard.board = NSPasteboard(name: .init("HilltopProofs"))
        let set = try await Stage(over: "*")
        try await set.settle(); set.scroll(up: 350); try await set.settle()
        try await set.film("copy", to: out, times) { set.click(659, 222) }
    }
    if wants("fill") {
        let set = try await Stage(), s = set.store
        try await set.settle()
        try await set.film("fill", to: out, [0, 25, 45, 65, 85, 110, 140, 200]) { s.keep.drafts["kart"] = "T" }
    }
    // The top of the window with the first icons, and the middle where the birds are.
    let top = CGRect(x: 0.32, y: 0, width: 0.68, height: 0.3), page = CGRect(x: 0.32, y: 0, width: 0.68, height: 1)
    if wants("lands") {
        let set = try await Stage()
        try await set.settle()
        try await set.film("lands", to: out, [0, 60, 120, 200, 300, 400, 500, 700], part: top) { Task { try? await set.source.arrive(Member(seat: "s-mika", name: "Mika", kind: .person, invitedBy: "Robin"), in: "kart") } }
    }
    if wants("meet") {
        for (name, says) in [("meet", false), ("meet-and-say", true)] {
            let set = try await Stage(Sample.source(fresh: true)), chat = set.store.selection!, robin = Sample.room.first { $0.name == "Robin" }!
            try await set.settle()
            try await set.film(name, to: out, [0, 60, 150, 300, 500, 700, 900, 1100, 1300, 1500, 1600, 1800], part: page) {
                Task { try? await set.source.arrive(robin, in: chat); if says { try? await Task.sleep(for: .milliseconds(450)); try? await set.source.say("Hi! What are we making?", as: robin, in: chat) } }
            }
        }
    }
    if wants("go") {
        let set = try await Stage(), s = set.store
        try await set.settle()
        // A search finds one, and then the same one again.
        func go(_ words: String) async { if let found = try? await set.source.search(words).messages.first { s.openFound(message: found) } }
        for name in ["go", "go-again"] { try await set.film(name, to: out, [0, 40, 200, 700, 1200, 1350, 1500, 1800], part: page) { Task { await go("laps") } } }
        let tall = "Notes from the long evening.\n\n" + (1...30).map { "Lap \($0) held the line, and the kart never left the road." }.joined(separator: "\n\n") + "\n\nThe windmill goes beside the last corner.\n\n" + (31...50).map { "Lap \($0) held the line, and the kart never left the road." }.joined(separator: "\n\n")
        try await set.source.say(tall, as: member(s, "Finch"), in: "kart"); for i in 0..<6 { try await set.source.say("Good. That was \(i).", as: member(s, "Lee"), in: "kart") }
        try await set.settle()
        try await set.film("go-tall", to: out, [0, 40, 100, 200, 700, 1200, 1500, 1800], part: page) { Task { await go("windmill") } }
    }
    if wants("react") {
        let set = try await Stage(), s = set.store, last = s.messages["kart"]!.last(where: \.isTalk)!
        try await set.settle()
        try await set.film("react", to: out, times) { Task { try? await set.source.react("🎉", to: last.id, in: "kart", remove: false) } }
        try await set.film("react-count", to: out, times) { Task { try? await set.source.react("🎉", to: last.id, in: "kart", as: member(s, "Robin")) } }
        try await set.film("react-more", to: out, times) { Task { try? await set.source.react("🎉", to: last.id, in: "kart", as: member(s, "Lee")) } }
        try await set.film("react-back", to: out, times) { Task { _ = try? await set.source.react("🎉", to: last.id, in: "kart", remove: true); _ = try? await set.source.react("🎉", to: last.id, in: "kart", as: member(s, "Robin"), remove: true) } }
        try await set.film("react-gone", to: out, times) { Task { _ = try? await set.source.react("🎉", to: last.id, in: "kart", as: member(s, "Lee"), remove: true) } }
    }
}

/// A window with a chat in it, and a camera.
@MainActor private final class Stage {
    let source: SampleSource, store: ChatStore, window: NSWindow
    private typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    /// macOS lets a program take pictures of its own windows. The newer way needs someone's permission.
    private static let capture = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), to: Capture.self)

    init(_ from: SampleSource = Sample.source(), size: NSSize = NSSize(width: 760, height: 520), over: Message.ID? = nil) async throws {
        source = from
        store = await HilltopProofs.store(source)
        window = Still(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.ignoresMouseEvents = true
        let dark = CommandLine.arguments.contains("--dark")
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: MainWindow(store: store).environment(\._accessibilityReduceMotion, CommandLine.arguments.contains("--still")).dynamicTypeSize(CommandLine.arguments.contains("--large") ? .accessibility3 : .large).environment(\.previewControls, over).environment(\.controlActiveState, .key).frame(width: size.width, height: size.height))
        let screen = NSScreen.main!.frame
        window.setFrameOrigin(NSPoint(x: CommandLine.arguments.contains("--left") ? screen.minX + 40 - size.width : screen.maxX - 40, y: screen.minY + 80))
        window.orderFrontRegardless()
        Task { [store] in await store.run() }
    }
    /// Another window may cover this one, and then the list would hold still.
    func settle() async throws { try await Task.sleep(for: .milliseconds(1200)); (list(window.contentView!) as? TalkScroll)?.movesUnseen = true }

    private func picture() -> CGImage? { Self.capture(.null, 1 << 3, UInt32(window.windowNumber), 1 | 1 << 3)?.takeRetainedValue() }

    /// Pictures as fast as they come, then the ones nearest to each time, beside each other.
    func film(_ name: String, to out: URL, _ times: [Int], part from: CGRect = CGRect(x: 0.32, y: 0.4, width: 0.68, height: 0.6), over: (CGImage, CGRect)? = nil, act: () -> Void) async throws {
        guard let before = picture() else { return print("no picture") }
        var taken: [(at: Int, image: CGImage)] = []
        let start = ContinuousClock.now
        act()
        while true {
            try await Task.sleep(for: .milliseconds(4))
            let at = Int((ContinuousClock.now - start) / .milliseconds(1))
            if let image = picture() { taken.append((at, image)) }
            if at > times.last! + 40 { break }
        }
        let chosen = [(at: -1, image: before)] + times.dropFirst().compactMap { t in taken.min { abs($0.at - t) < abs($1.at - t) } }
        print(name, "visible:", window.occlusionState.contains(.visible), "pictures:", taken.count, chosen.map(\.at))
        let scale = CGFloat(before.width) / window.frame.width
        let all = window.frame.size, w = all.width * from.width, h = all.height * from.height, columns = 4, rows = (chosen.count + columns - 1) / columns
        let sheet = NSImage(size: NSSize(width: CGFloat(columns) * (w + 12) + 12, height: CGFloat(rows) * (h + 30) + 12), flipped: true) { sheet in
            NSColor.gray.setFill(); sheet.fill()
            for (i, one) in chosen.enumerated() {
                let x = 12 + CGFloat(i % columns) * (w + 12), y = 24 + CGFloat(i / columns) * (h + 30)
                NSAttributedString(string: one.at < 0 ? "before" : "\(one.at) ms", attributes: [.foregroundColor: NSColor.white, .font: NSFont.boldSystemFont(ofSize: 13)]).draw(at: NSPoint(x: x, y: y - 19))
                let part = one.image.cropping(to: CGRect(x: from.minX * all.width * scale, y: from.minY * all.height * scale, width: w * scale, height: h * scale))!
                NSImage(cgImage: part, size: NSSize(width: w, height: h)).draw(in: NSRect(x: x, y: y, width: w, height: h), from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
                if let over, one.at < 0 {
                    NSBezierPath(rect: NSRect(x: x, y: y, width: w, height: h)).setClip()
                    NSImage(cgImage: over.0, size: over.1.size).draw(in: over.1.offsetBy(dx: x - from.minX * all.width, dy: y - from.minY * all.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                    NSBezierPath(rect: sheet).setClip()
                }
            }
            return true
        }
        let rep = NSBitmapImageRep(cgImage: sheet.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
        try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("\(name).png"))
    }
    /// A click, from the top left of the window, or of the popover over it. The real pointer stays where it is.
    func click(_ x: CGFloat, _ y: CGFloat, popover: Bool = false) {
        guard let into = popover ? NSApp.windows.last(where: { "\($0.className)".contains("Popover") && $0.isVisible }) : window, let all = into.contentView?.bounds.size else { return print("nothing to click") }
        if popover { into.makeKey() }
        func send(_ type: NSEvent.EventType) {
            into.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: all.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: into.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        send(.leftMouseDown)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { send(.leftMouseUp) }
    }
    /// The row of emoji, and where it belongs.
    func popover(at foot: CGPoint) -> (CGImage, CGRect)? {
        guard let popover = NSApp.windows.last(where: { "\($0.className)".contains("Popover") && $0.isVisible }), let image = Self.capture(.null, 1 << 3, UInt32(popover.windowNumber), 1 | 1 << 3)?.takeRetainedValue() else { return nil }
        let size = popover.frame.size; popover.orderOut(nil)
        return (image, CGRect(x: foot.x - size.width / 2, y: foot.y - 6, width: size.width, height: size.height))
    }
    func flight(to id: Message.ID, from place: CGPoint) -> CGPoint? {
        (list(window.contentView!) as? TalkScroll)?.edges.flight(id, window.convertPoint(toScreen: NSPoint(x: place.x, y: window.frame.height - place.y)))
    }
    private func list(_ view: NSView) -> NSScrollView? { "\(type(of: view))" == "TalkScroll" ? view as? NSScrollView : view.subviews.lazy.compactMap { self.list($0) }.first }
    func scroll(up: CGFloat) {
        guard let list = list(window.contentView!) else { return }
        list.contentView.setBoundsOrigin(NSPoint(x: 0, y: list.contentView.bounds.minY - up))
    }
}

private final class Still: NSWindow {
    override func constrainFrameRect(_ rect: NSRect, to screen: NSScreen?) -> NSRect { rect }
}
#endif
