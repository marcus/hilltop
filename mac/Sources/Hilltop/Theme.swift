import AppKit
import SwiftUI
import HilltopCore

extension Color {
    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
}

/// Hilltop's palette: cedar teal and honey. Every text colour pairs with
/// its fill at WCAG AA contrast or better in both appearances.
enum Theme {
    static let brand = Color.dynamic(light: NSColor(srgbRed: 0.082, green: 0.361, blue: 0.333, alpha: 1),
                                     dark: NSColor(srgbRed: 0.42, green: 0.78, blue: 0.73, alpha: 1))
    static let hillBack = Color.dynamic(light: NSColor(srgbRed: 0.67, green: 0.86, blue: 0.79, alpha: 1),
                                        dark: NSColor(srgbRed: 0.16, green: 0.34, blue: 0.32, alpha: 1))
    static let hillFront = Color.dynamic(light: NSColor(srgbRed: 0.26, green: 0.56, blue: 0.51, alpha: 1),
                                         dark: NSColor(srgbRed: 0.11, green: 0.27, blue: 0.25, alpha: 1))
    static let sun = Color.dynamic(light: NSColor(srgbRed: 0.98, green: 0.80, blue: 0.42, alpha: 1),
                                   dark: NSColor(srgbRed: 0.93, green: 0.72, blue: 0.36, alpha: 1))
    static let sky = Color.dynamic(light: NSColor(srgbRed: 0.93, green: 0.96, blue: 0.92, alpha: 1),
                                   dark: NSColor(srgbRed: 0.11, green: 0.14, blue: 0.12, alpha: 1))

    static func bubble(_ speaker: Speaker) -> Color {
        switch speaker {
        case .me: return Color.dynamic(light: NSColor(srgbRed: 0.082, green: 0.361, blue: 0.333, alpha: 1),
                                       dark: NSColor(srgbRed: 0.08, green: 0.38, blue: 0.35, alpha: 1))
        case .myAgent: return Color.dynamic(light: NSColor(srgbRed: 0.88, green: 0.95, blue: 0.94, alpha: 1),
                                            dark: NSColor(srgbRed: 0.10, green: 0.22, blue: 0.21, alpha: 1))
        case .them: return Color.dynamic(light: NSColor(srgbRed: 0.91, green: 0.91, blue: 0.93, alpha: 1),
                                         dark: NSColor(srgbRed: 0.25, green: 0.25, blue: 0.27, alpha: 1))
        case .theirAgent: return Color.dynamic(light: NSColor(srgbRed: 0.97, green: 0.92, blue: 0.84, alpha: 1),
                                               dark: NSColor(srgbRed: 0.30, green: 0.25, blue: 0.17, alpha: 1))
        }
    }

    static func bubbleText(_ speaker: Speaker) -> Color {
        speaker == .me ? .white : .primary
    }

    static func canceledBubble(_ speaker: Speaker) -> Color {
        Color.dynamic(light: NSColor(srgbRed: 0.92, green: 0.93, blue: 0.93, alpha: 1),
                      dark: NSColor(srgbRed: 0.21, green: 0.22, blue: 0.22, alpha: 1))
    }

    static func canceledBubbleText(_ speaker: Speaker) -> Color {
        Color.dynamic(light: NSColor(srgbRed: 0.30, green: 0.33, blue: 0.33, alpha: 1),
                      dark: NSColor(srgbRed: 0.72, green: 0.75, blue: 0.75, alpha: 1))
    }

    static func avatar(_ speaker: Speaker) -> Color {
        switch speaker {
        case .me, .myAgent: return brand
        case .them: return Color.dynamic(light: .systemGray, dark: .systemGray)
        case .theirAgent: return Color.dynamic(light: NSColor(srgbRed: 0.66, green: 0.45, blue: 0.16, alpha: 1),
                                               dark: NSColor(srgbRed: 0.85, green: 0.65, blue: 0.35, alpha: 1))
        }
    }
}

/// Rolling hills under a low sun, drawn rather than shipped as an image so it scales and adapts.
struct HillsArt: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                LinearGradient(colors: [Theme.hillBack.opacity(0.36), Theme.sky, Theme.sun.opacity(0.30)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle()
                    .fill(Theme.sun)
                    .frame(width: h * 0.32, height: h * 0.32)
                    .position(x: w * 0.68, y: h * 0.42)
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h * 0.70))
                    p.addQuadCurve(to: CGPoint(x: w * 0.55, y: h * 0.62), control: CGPoint(x: w * 0.25, y: h * 0.38))
                    p.addQuadCurve(to: CGPoint(x: w, y: h * 0.60), control: CGPoint(x: w * 0.80, y: h * 0.50))
                    p.addLine(to: CGPoint(x: w, y: h))
                    p.addLine(to: CGPoint(x: 0, y: h))
                    p.closeSubpath()
                }
                .fill(Theme.hillBack)
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h * 0.88))
                    p.addQuadCurve(to: CGPoint(x: w * 0.62, y: h * 0.80), control: CGPoint(x: w * 0.36, y: h * 0.56))
                    p.addQuadCurve(to: CGPoint(x: w, y: h * 0.76), control: CGPoint(x: w * 0.86, y: h * 0.92))
                    p.addLine(to: CGPoint(x: w, y: h))
                    p.addLine(to: CGPoint(x: 0, y: h))
                    p.closeSubpath()
                }
                .fill(Theme.hillFront)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The shipped valley illustration, with the existing native drawing as a development fallback.
struct ValleyArt: View {
    var body: some View {
        GeometryReader { geo in
            if let url = Bundle.main.url(forResource: "valley", withExtension: "webp"), let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height).clipped()
            } else { HillsArt() }
        }
        .clipShape(Ellipse())
        .accessibilityHidden(true)
    }
}

/// Keep the single invitation action legible even in a background window.
struct InvitationAction: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .padding(.vertical, 10).padding(.horizontal, 14)
            .foregroundStyle(Color.white)
            .background(Theme.bubble(.me), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.55)
    }
}

/// A round avatar for people and a rounded square for agents.
struct Avatar: View {
    let name: String
    let speaker: Speaker
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            if speaker.isAgent {
                RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).fill(Theme.avatar(speaker).opacity(0.18))
                Text(Presentation.initials(name))
                    .font(.system(size: size * 0.34, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.avatar(speaker))
            } else {
                Circle().fill(speaker == .me ? Theme.bubble(.me) : Theme.avatar(speaker))
                Text(Presentation.initials(name))
                    .font(.system(size: size * 0.4, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A small capsule label, used for "Example" and the isolated-state marker.
struct Tag: View {
    let text: String
    var color: Color = Theme.brand

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }
}
