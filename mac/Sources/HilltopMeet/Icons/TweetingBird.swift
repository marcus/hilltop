import SwiftUI

/// Your bird in an empty chat, which hops now and then. When someone joins, it meets theirs. Nothing runs between hops except the sleep.
struct TweetingBird: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @State private var tweet = 0
    private let icon: MemberIcon
    /// Tweets once, this long after it is there, and then rests.
    private let greets: Double?

    init(_ me: Member, in chat: Chat, size: CGFloat, greets: Double? = nil) {
        icon = MemberIcon(me, in: chat, size: size); self.greets = greets
    }

    var body: some View {
        if !motion.reduced, icon.picture ?? "" == "", let entry = IconCatalog.entry(named: icon.name), let bird = BirdArt(rawValue: entry.subject) {
            animated(bird)
        } else { icon.modifier(LandsOnce(isNew: greets != nil)) }
    }

    @ViewBuilder private func animated(_ bird: BirdArt) -> some View {
        #if DEBUG
        if ProcessInfo.processInfo.environment["HILLTOP_SCENE"] == "tweet" {
            frame(bird, at: 0.35)
        } else {
            hopping(bird)
        }
        #else
        hopping(bird)
        #endif
    }

    private func hopping(_ bird: BirdArt) -> some View {
        KeyframeAnimator(initialValue: 0.0, trigger: tweet) { progress in
            frame(bird, at: progress)
        } keyframes: { _ in
            MoveKeyframe(0.0)
            LinearKeyframe(1.0, duration: 0.68)
        }
        .task(id: greets) {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(greets ?? Double.random(in: 5...7))) } catch { return }
                tweet += 1
                if greets != nil { return }
            }
        }
    }

    private func frame(_ bird: BirdArt, at t: Double) -> some View {
        let hop = sin(.pi * min(1, t / 0.66))
        let beak = bird.beak, scale = icon.size / 100
        return icon.overlay {
            if t > 0.1 && t < 1 {
                Path { path in
                    let start = 6 + t * 24
                    for i in -1...1 {
                        let angle = (beak.angle + Double(i) * 30) * .pi / 180
                        func point(_ r: Double) -> CGPoint {
                            CGPoint(x: scale * (beak.x + cos(angle) * r), y: scale * (beak.y + sin(angle) * r - t * t * 22))
                        }
                        path.move(to: point(start))
                        path.addLine(to: point(start + (i == 0 ? 10 : 7)))
                    }
                }
                .stroke(Color(theme.ink), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .opacity(min(1, (t - 0.1) * 5, (1 - t) * 2))
            }
        }
        .modifier(Hop(height: hop, lift: 5))
        .accessibilityHidden(true)
    }
}

private struct Hop: ViewModifier {
    /// From 0 on the ground to 1 at the top.
    let height: Double, lift: CGFloat
    func body(content: Content) -> some View { content.rotationEffect(.degrees(-7 * height)).offset(y: -lift * height) }
}

/// Someone who has just joined lands among the others and hops once, the way your own bird does in an empty chat.
struct LandsOnce: ViewModifier {
    @Environment(\.motion) private var motion
    /// As it was when this was made.
    @State private var isNew: Bool
    @State private var hops = 0
    init(isNew: Bool) { _isNew = State(initialValue: isNew) }

    @ViewBuilder func body(content: Content) -> some View {
        if isNew, !motion.reduced {
            KeyframeAnimator(initialValue: 0.0, trigger: hops) { content.modifier(Hop(height: $0, lift: 5)) } keyframes: { _ in
                CubicKeyframe(1, duration: 0.24); CubicKeyframe(0, duration: 0.24)
            }
            .task { try? await Task.sleep(for: .seconds(Motion.glide.duration)); hops += 1 }
        } else { content }
    }
}

/// The birds in the middle of a chat that nobody has written in: yours, and for a moment whoever is the first to join.
struct Birds: View {
    @Environment(\.motion) private var motion
    let chat: Chat, size: CGFloat
    /// From when theirs sets off until both have hopped.
    static let meeting = 1.5
    var body: some View {
        let other = chat.others.first
        ZStack {
            if let me = chat.me { TweetingBird(me, in: chat, size: size, greets: other == nil ? nil : 0.75).offset(x: other == nil ? 0 : -size * 0.58) }
            if let other {
                TweetingBird(other, in: chat, size: size, greets: 0.15)
                    // Every bird is drawn looking to the right, and this one looks at yours. A photo stays as it is.
                    .scaleEffect(x: other.kind == .person && other.picture ?? "" == "" ? -1 : 1)
                    .offset(x: size * 0.58).transition(.offset(x: size * 0.8).combined(with: .opacity))
            }
        }
        .animation(motion.slide, value: other?.id).accessibilityHidden(true)
    }
}

/// Whether an empty chat still shows after someone has joined, so that the two birds can meet. The conversation is there meanwhile, and words end it at once.
struct Meets: ViewModifier {
    @Environment(\.motion) private var motion
    /// Nobody but you is here, and nothing has been said.
    let empty: Bool, said: Bool
    @Binding var wasEmpty: Bool
    func body(content: Content) -> some View {
        content
            .onChange(of: empty, initial: true) { if empty { wasEmpty = true } }
            .onChange(of: said || motion.reduced) { _, over in if over, !empty { wasEmpty = false } }
            .task(id: empty) {
                guard !empty, wasEmpty else { return }
                try? await Task.sleep(for: .seconds(motion.reduced ? 0 : Birds.meeting))
                if !Task.isCancelled { wasEmpty = false }
            }
    }
}
