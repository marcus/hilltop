import SwiftUI

/// Pull a message to the left to reply in its thread. It follows your finger, and a light tap says when letting go will reply.
/// Going back is a swipe the other way, and code and tables that scroll sideways keep doing so.
struct SwipesToReply: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    /// Nil where there is no thread to go to.
    let reply: (() -> Void)?
    @State private var pull: CGFloat = 0
    /// Where your finger is, for a message that is taller than a few lines.
    @State private var finger: CGFloat?
    private var caught: Bool { pull >= Self.catches }
    private static let catches: CGFloat = 60, size: CGFloat = 32

    func body(content: Content) -> some View {
        content
            .offset(x: -pull)
            .overlay(alignment: .trailing) { if pull > 0 { arrow } }
            .gesture(Pull(isOn: reply != nil) { finger = $0 } moved: { far in
                // It gives way a little after it catches, and no further.
                pull = far <= Self.catches ? max(0, far) : Self.catches + 40 * (1 - 1 / ((far - Self.catches) / 80 + 1))
            } ended: { replies in
                let caught = caught
                withAnimation(motion.slide) { pull = 0 }
                if replies, caught { reply?() }
            })
            .sensoryFeedback(trigger: caught) { _, now in now ? .impact(weight: .light) : nil }
    }

    private var arrow: some View {
        GeometryReader { space in
            let near = min(pull / Self.catches, 1), tall = space.size.height > 160
            symbol(theme.secondary, on: theme.control)
                .overlay { symbol(theme.onButton, on: theme.button).mask { Circle().scaleEffect(caught ? 1 : 0) } }
                .animation(motion.slide, value: caught)
                .scaleEffect(0.6 + 0.4 * near).opacity(near)
                // Halfway into the room the message leaves.
                .position(x: space.size.width - max(pull, Self.size) / 2 + 4, y: tall ? min(max(finger ?? 0, Self.size), space.size.height - Self.size) : space.size.height / 2)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    private func symbol(_ ink: UInt32, on fill: UInt32) -> some View {
        Image(systemName: "arrowshape.turn.up.left.fill").font(.smallSymbol.weight(.semibold)).dynamicTypeSize(.large).foregroundStyle(Color(ink))
            .frame(width: Self.size, height: Self.size).background(Color(fill), in: Circle())
    }

    /// Begins only for a finger that goes left, so everything else someone does with a message goes on as it was.
    private struct Pull: UIGestureRecognizerRepresentable {
        let isOn: Bool
        let began: (CGFloat) -> Void, moved: (CGFloat) -> Void, ended: (Bool) -> Void
        init(isOn: Bool, began: @escaping (CGFloat) -> Void, moved: @escaping (CGFloat) -> Void, ended: @escaping (Bool) -> Void) { self.isOn = isOn; self.began = began; self.moved = moved; self.ended = ended }

        func makeCoordinator(converter: CoordinateSpaceConverter) -> Judge { Judge() }
        func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
            let pan = UIPanGestureRecognizer()
            pan.maximumNumberOfTouches = 1; pan.delegate = context.coordinator; pan.isEnabled = isOn
            return pan
        }
        func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { pan.isEnabled = isOn }
        func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
            switch pan.state {
            // From here, so it doesn't jump by as far as it took to be sure.
            case .began: pan.setTranslation(.zero, in: pan.view); began(context.converter.localLocation.y)
            case .changed: moved(-pan.translation(in: pan.view).x)
            case .ended: ended(true)
            case .cancelled, .failed: ended(false)
            default: break
            }
        }

        final class Judge: NSObject, UIGestureRecognizerDelegate {
            func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
                guard let pan = gesture as? UIPanGestureRecognizer, let view = pan.view else { return false }
                let speed = pan.velocity(in: view)
                guard speed.x < 0, -speed.x > abs(speed.y) * 1.5 else { return false }
                // Something under the finger that scrolls sideways goes first, also when it is at its end.
                var under = view.hitTest(pan.location(in: view), with: nil)
                while let one = under {
                    if let scroll = one as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 1 { return false }
                    under = one.superview
                }
                return true
            }
        }
    }
}
