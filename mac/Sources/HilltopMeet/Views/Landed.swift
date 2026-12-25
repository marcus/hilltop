import SwiftUI

/// The message you went to, from a search or from Chat Info. It has a soft tint for a moment, so your eye lands on it, and says where the part you were looking for is.
struct Landed: ViewModifier {
    /// Where a row begins, for how far down it something is.
    static let row = "row"
    let store: ChatStore, message: Message.ID, place: String

    func body(content: Content) -> some View {
        let landing = store.landing.flatMap { $0.place == place && $0.reading.message == message ? $0 : nil }
        content.environment(\.landing, landing)
            .overlayPreferenceValue(SoughtPart.Shown.self) { spot in
                if let landing {
                    GeometryReader { space in
                        let top = space.frame(in: .named(Self.row)).minY, line = landing.spot == nil ? 0 : spot.map { space[$0.bounds].minY + space[$0.bounds].height * $0.part }
                        Color.clear.preference(key: Place.self, value: line.map { Place(message: message, count: landing.count, down: top + $0) })
                    }.allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .backgroundPreferenceValue(SoughtPart.Shown.self) { spot in
                if let landing {
                    GeometryReader { space in
                        // All of a long message would be all of the window, and say nothing.
                        let whole = CGRect(origin: .zero, size: space.size), part = space.size.height > 400 ? spot.map { space[$0.bounds] } ?? whole : whole
                        Tint(landing: landing).padding(.horizontal, -8).padding(.vertical, part == whole ? -6 : -3)
                            .frame(width: part.width, height: part.height).offset(x: part.minX, y: part.minY)
                    }.id(landing.count).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }

    /// How far down its row the part you went to starts.
    struct Place: Equatable, PreferenceKey {
        let message: Message.ID, count: Int, down: CGFloat
        static var defaultValue: Place? { nil }
        static func reduce(value: inout Place?, nextValue: () -> Place?) { value = value ?? nextValue() }
    }

    /// A row may be made a little later, or again when you scroll back to it, so it takes only the time that is left.
    private struct Tint: View {
        @Environment(\.theme) private var theme
        @Environment(\.motion) private var motion
        let landing: ChatStore.Landing
        @State private var gone = false
        private static let stays = 1.1
        var body: some View {
            let left = Self.stays - landing.at.duration(to: .now) / .seconds(1)
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(theme.selection))
                .opacity(gone || left < 0 ? 0 : 0.6)
                .task {
                    if left > 0 { try? await Task.sleep(for: .seconds(left)) }
                    withAnimation(motion.leave) { gone = true }
                }
        }
    }
}

extension SoughtPart {
    struct Shown: PreferenceKey {
        struct Part { let bounds: Anchor<CGRect>, part: Double }
        static var defaultValue: Part? { nil }
        static func reduce(value: inout Part?, nextValue: () -> Part?) { value = value ?? nextValue() }
    }
}

extension EnvironmentValues {
    /// For the parts of the message you went to.
    @Entry var landing: ChatStore.Landing? = nil
}

extension View {
    /// Says where this is when it's what you went to.
    func isSpot(block: Int?, item: Int? = nil) -> some View { modifier(IsSpot(block: block, item: item)) }
}
private struct IsSpot: ViewModifier {
    @Environment(\.landing) private var landing
    let block: Int?, item: Int?
    func body(content: Content) -> some View {
        content.background {
            if let spot = landing?.spot, spot.block == block, spot.item == item { Color.clear.anchorPreference(key: SoughtPart.Shown.self, value: .bounds) { .init(bounds: $0, part: spot.part) } }
        }
    }
}
