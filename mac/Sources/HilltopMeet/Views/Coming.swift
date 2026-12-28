import SwiftUI

/// How a message comes into the chat you're looking at. Nil for history, which is already there.
/// A row may be made a little after its message came, so it takes only the time that is left.
struct Coming: Equatable {
    enum From: Equatable {
        case someone
        /// Where the icon and the three dots were.
        case dots(row: CGFloat, line: CGFloat)
        /// Where the last of your words ended in the box you wrote them in.
        case box(CGPoint)
    }
    let at: ContinuousClock.Instant, from: From

    @MainActor init?(_ store: ChatStore, for message: Message.ID, in place: String) {
        guard let arrival = store.arrival, arrival.id == message else { return nil }
        at = arrival.at
        switch arrival.from {
        case .dots: from = store.dotsAt[place].map { .dots(row: $0.row, line: $0.line) } ?? .someone
        // In another place your words are new like any other.
        case .box(let box): from = box == place ? store.writtenAt[place].map { .box($0) } ?? .someone : .someone
        case .someone: from = .someone
        }
    }
    /// In what the dots and what takes their place say where they are. An iPhone scrolls meanwhile, and the page doesn't notice.
    #if os(macOS)
    static var space: GlobalCoordinateSpace { .global }
    #else
    static let page = "page"
    static var space: NamedCoordinateSpace { .named(page) }
    #endif
    /// From one, as it sets off, to nothing.
    func left(_ motion: Motion) -> Double { motion.reduced ? 0 : max(0, 1 - at.duration(to: .now) / .seconds(Motion.glide.duration)) }
}

extension EnvironmentValues {
    /// For the parts of a message that come in their own way.
    @Entry var coming: Coming? = nil
}

/// Fades in what wasn't there. Your own words were, in the box, and so were an icon and a name with three dots under it. Those come from where they were.
struct ComesIn: ViewModifier {
    enum Part { case row, byline, words }
    @Environment(\.motion) private var motion
    let part: Part
    /// As it was when this was made. Another message may come before this one is there.
    @State private var coming: Coming?
    @State private var shown = false
    init(_ part: Part, _ coming: Coming?) { self.part = part; _coming = State(initialValue: coming) }

    @ViewBuilder func body(content: Content) -> some View {
        if let coming {
            let left = shown ? 0 : coming.left(motion)
            switch (coming.from, part) {
            case (.someone, .row), (.box, .byline):
                content.opacity(1 - left).animation(motion.slide, value: shown).onAppear { shown = true }
            case (.dots(let row, _), .byline):
                content.modifier(Comes(from: row, left: left)).animation(motion.slide, value: shown).onAppear { shown = true }
            case (.dots(_, let line), .words):
                content.opacity(left > 0 ? 0 : 1).animation(motion.quick?.delay(0.08), value: shown)
                    // They come to rest on the line, and then the words are there.
                    .overlay(alignment: .topLeading) { Dots(moving: false).opacity(left * 0.7).offset(y: left > 0 ? 0 : 5).animation(motion.quick, value: shown).accessibilityHidden(true) }
                    .modifier(Comes(from: line, left: left)).animation(motion.slide, value: shown).onAppear { shown = true }
            default: content
            }
        } else { content }
    }
}

/// On its way in the conversation, from where something was to wherever this is by now.
private struct Comes: ViewModifier {
    let from: CGFloat, left: Double
    func body(content: Content) -> some View { content.visualEffect { [from, left] view, place in view.offset(y: (from - place.frame(in: Coming.space).minY) * left) } }
}

/// A picture on a button that becomes another in the same place.
struct Becomes<Value: Equatable>: ViewModifier {
    @Environment(\.motion) private var motion
    let value: Value
    func body(content: Content) -> some View {
        content.contentTransition(motion.reduced ? .identity : .symbolEffect(.replace, options: .speed(2))).animation(motion.slide, value: value)
    }
}

/// Fills with blue from the middle once there is something to send. The arrow is clear all the way.
struct SendArrow: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    let ready: Bool, size: CGFloat
    /// It keeps new words for a message instead.
    var saves = false
    var body: some View {
        arrow(theme.secondary, on: theme.control)
            .overlay { arrow(theme.onButton, on: theme.button).mask { Circle().scaleEffect(ready ? 1 : 0) }.accessibilityHidden(true) }
            .animation(motion.slide, value: ready)
    }
    private func arrow(_ ink: UInt32, on fill: UInt32) -> some View {
        Image(systemName: saves ? "checkmark" : "arrow.up").foregroundStyle(Color(ink)).frame(width: size, height: size).background(Color(fill), in: Circle())
    }
}

/// A reply is on its way. As tall as a line of words, which come in its place.
struct Dots: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(\.offscreen) private var offscreen
    var moving = true
    var body: some View {
        Text(" ").font(theme.type.message).overlay(alignment: .leading) {
            Image(systemName: "ellipsis").font(theme.type.panelTitle).foregroundStyle(Color(theme.secondary)).fixedSize()
                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: moving && !motion.reduced && !offscreen)
        }
    }
}
