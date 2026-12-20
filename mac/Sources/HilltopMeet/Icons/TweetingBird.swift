import SwiftUI

/// Only the bird in an empty chat moves. Nothing runs between hops except the sleep.
struct TweetingBird: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @State private var tweet = 0
    private let icon: MemberIcon

    init(_ me: Member, in chat: Chat, size: CGFloat) {
        icon = MemberIcon(me, in: chat, size: size)
    }

    var body: some View {
        if !motion.reduced, let entry = IconCatalog.entry(named: icon.name), let bird = BirdArt(rawValue: entry.subject) {
            animated(bird)
        } else { icon }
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
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(Double.random(in: 5...7))) } catch { return }
                tweet += 1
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
        .rotationEffect(.degrees(-7 * hop))
        .offset(y: -5 * hop)
        .accessibilityHidden(true)
    }
}
