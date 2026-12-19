import SwiftUI

/// Clear Day. Plain hex values, so the palette can be quoted and its contrast tested.
public struct Theme: Sendable {
    public let page, sidebar, field, selection, ink, secondary, accent, button, code, divider, outline, control, alert: UInt32

    public static let light = Theme(page: 0xFFFFFF, sidebar: 0xEFF6FD, field: 0xFFFFFF, selection: 0xCFE4FA, ink: 0x15202C, secondary: 0x526173,
                                    accent: 0x1565CC, button: 0x1A6CD6, code: 0xEFF5FC, divider: 0xDCE4EC, outline: 0x8494A5, control: 0xE6EDF5, alert: 0xB3261E)
    public static let dark = Theme(page: 0x15191F, sidebar: 0x1C232C, field: 0x2A333E, selection: 0x2B4766, ink: 0xEFF3F7, secondary: 0xA9B5C2,
                                   accent: 0x79B8FF, button: 0x1F6CCF, code: 0x1C2632, divider: 0x2D3540, outline: 0x6B7887, control: 0x303A46, alert: 0xFF9B90)
}


private struct ThemeKey: EnvironmentKey { static let defaultValue = Theme.light }
extension EnvironmentValues {
    var theme: Theme { get { self[ThemeKey.self] } set { self[ThemeKey.self] = newValue } }
}

/// Follows the window's appearance. Apply once at the top of a window.
struct Themed: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let theme = scheme == .dark ? Theme.dark : .light
        content.environment(\.theme, theme).tint(Color(theme.accent))
    }
}

/// The main action and its neighbours.
struct ActionButton: ButtonStyle {
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var enabled
    var primary = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(primary && enabled ? .white : Color(theme.ink))
            .padding(.horizontal, 16).frame(height: 32)
            .background(Color(primary && enabled ? theme.button : theme.control), in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// A text field whose placeholder is dark enough to read. The system's own is too faint on these colors.
struct PlainField: View {
    @Environment(\.theme) private var theme
    let label: String
    @Binding var text: String
    var axis: Axis = .horizontal

    var body: some View {
        TextField(label, text: $text, prompt: Text(""), axis: axis)
            .textFieldStyle(.plain).accessibilityLabel(label).foregroundStyle(Color(theme.ink))
            .background(alignment: .topLeading) {
                if text.isEmpty { Text(label).foregroundStyle(Color(theme.secondary)).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
            }
    }
}

struct ToolButton: View {
    @Environment(\.theme) private var theme
    let label: String, symbol: String, action: () -> Void
    init(_ label: String, symbol: String, action: @escaping () -> Void) { self.label = label; self.symbol = symbol; self.action = action }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(Color(theme.secondary)).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

// Offscreen views have no window compositor to draw Liquid Glass.
private struct Offscreen: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    public var offscreen: Bool { get { self[Offscreen.self] } set { self[Offscreen.self] = newValue } }
}

struct FloatingButton: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.offscreen) private var offscreen
    var primary = false
    var large = false

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, *), !offscreen {
            if primary {
                content.buttonStyle(.glassProminent).tint(Color(theme.button))
            } else {
                content.buttonStyle(.glass).foregroundStyle(Color(theme.ink))
            }
        } else {
            content.buttonStyle(PlainCapsule(primary: primary, large: large))
        }
    }

    private struct PlainCapsule: ButtonStyle {
        @Environment(\.theme) private var theme
        @Environment(\.isEnabled) private var enabled
        let primary, large: Bool
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(primary && enabled ? .white : Color(enabled ? theme.ink : theme.secondary))
                .padding(.horizontal, 16).frame(height: large ? 44 : 36)
                .background(Color(primary && enabled ? theme.button : theme.control), in: Capsule())
                .opacity(configuration.isPressed ? 0.8 : 1)
        }
    }
}

/// Move only the part that changed. Keep an explicit, instant path for Reduce Motion.
struct Motion {
    let reduced: Bool
    var quick: Animation? { reduced ? nil : .easeOut(duration: 0.16) }
    var slide: Animation? { reduced ? nil : .smooth(duration: 0.24) }
    var rise: AnyTransition { reduced ? .identity : .opacity.combined(with: .offset(y: 7)) }
}

extension EnvironmentValues {
    var motion: Motion { Motion(reduced: accessibilityReduceMotion) }
}
