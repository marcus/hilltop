import SwiftUI

/// Clear Day. Plain hex values, so the palette can be quoted and its contrast tested.
public struct Theme: Sendable {
    public let page, sidebar, field, selection, ink, secondary, accent, button, code, divider, outline, control, alert: UInt32
    /// Code has three colors of its own, and the rest is ink.
    public let codeString, codeNumber, codeWord: UInt32

    public static let light = Theme(page: 0xFFFFFF, sidebar: 0xEFF6FD, field: 0xFFFFFF, selection: 0xCFE4FA, ink: 0x15202C, secondary: 0x526173,
                                    accent: 0x1565CC, button: 0x1A6CD6, code: 0xEFF5FC, divider: 0xDCE4EC, outline: 0x8494A5, control: 0xE6EDF5, alert: 0xB3261E,
                                    codeString: 0x1C6B45, codeNumber: 0x8A4B00, codeWord: 0x7A3391)
    public static let dark = Theme(page: 0x15191F, sidebar: 0x1C232C, field: 0x2A333E, selection: 0x2B4766, ink: 0xEFF3F7, secondary: 0xA9B5C2,
                                   accent: 0x79B8FF, button: 0x1F6CCF, code: 0x1C2632, divider: 0x2D3540, outline: 0x6B7887, control: 0x303A46, alert: 0xFF9B90,
                                   codeString: 0x93D6AE, codeNumber: 0xF0BF80, codeWord: 0xD9AEEC)

    /// Words and symbols on a blue button, in both.
    let onButton: UInt32 = 0xFFFFFF
    /// Scannable QR codes always use black on white, even in dark mode.
    public let qrDark: UInt32 = 0x000000
    public let qrLight: UInt32 = 0xFFFFFF
}

#if os(macOS)
/// The type in DESIGN.md. Choose by what the words are for. `LookTests` keeps other sizes out of the views.
extension Font {
    static let message = Font.system(size: 13.5)
    static let name = Font.system(size: 13.5, weight: .semibold)
    /// A chat's title, and a heading inside a message.
    static let heading = Font.system(size: 15, weight: .semibold)
    static let panelTitle = Font.system(size: 18, weight: .semibold)
    static let screenTitle = Font.system(size: 26, weight: .semibold)
    /// The large field and button on a full screen.
    static let screenControl = Font.system(size: 15)
    static let control = Font.system(size: 13)
    static let button = Font.system(size: 13, weight: .medium)
    static let secondaryText = Font.system(size: 12)
    /// Times, counts and the line between days.
    static let detail = Font.system(size: 11)
    static let code = Font.system(size: 12, design: .monospaced)

    /// A symbol that is a button of its own.
    static let toolSymbol = Font.system(size: 15)
    /// A symbol beside words, or inside another control.
    static let smallSymbol = Font.system(size: 10)
}

extension NSFont {
    /// The same as `Font.message`, for the box you write in.
    static let message = NSFont.systemFont(ofSize: 13.5)
    static let button = NSFont.systemFont(ofSize: 13, weight: .medium)
    static let name = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
    static let heading = NSFont.systemFont(ofSize: 15, weight: .semibold)
    static let code = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    static let codeBold = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)
    /// The mark that opens a quote, beside its first line.
    static let quoteMark = NSFont.systemFont(ofSize: 18, weight: .semibold)
}
#else
/// The same names on the iPhone, as the system's text styles, so words follow the size someone chose.
extension Font {
    static let message = Font.body
    static let name = Font.body.weight(.semibold)
    static let heading = Font.headline
    static let panelTitle = Font.title2.weight(.semibold)
    static let screenTitle = Font.title.weight(.semibold)
    static let screenControl = Font.body
    static let control = Font.body
    static let button = Font.body.weight(.medium)
    static let secondaryText = Font.subheadline
    static let detail = Font.caption
    static let code = Font.footnote.monospaced()
    static let toolSymbol = Font.body.weight(.semibold)
    static let smallSymbol = Font.caption2
}

extension WritingLook.Fonts {
    /// The same as in the message, for the box you write in, at the size someone chose.
    init(for traits: UITraitCollection) {
        func font(_ style: UIFont.TextStyle, _ weight: UIFont.Weight? = nil) -> UIFont {
            let font = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits)
            return weight.map { UIFont(descriptor: font.fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: $0]]), size: 0) } ?? font
        }
        let code = font(.footnote).pointSize, message = font(.body)
        self.init(message: message, name: font(.body, .semibold), heading: font(.headline), code: .monospacedSystemFont(ofSize: code, weight: .regular),
                  codeBold: .monospacedSystemFont(ofSize: code, weight: .semibold), quoteMark: font(.title2, .semibold), scale: max(1, message.pointSize / 17), digit: 8)
    }
}
#endif

private struct ThemeKey: EnvironmentKey { static let defaultValue: Theme? = nil }
extension EnvironmentValues {
    // Resolve at the point of use, including presentations with their own environment.
    // The Mac thread panel can still supply its own code background.
    var theme: Theme {
        get { self[ThemeKey.self] ?? (colorScheme == .dark ? .dark : .light) }
        set { self[ThemeKey.self] = newValue }
    }
}

/// Follows the window's appearance. Apply once at the top of a window.
public struct Themed: ViewModifier {
    @Environment(\.theme) private var theme
    public init() {}
    public func body(content: Content) -> some View {
        content.tint(Color(theme.accent))
    }
}

#if os(iOS)
/// These labels already use the secondary color when disabled. PlainButtonStyle dims them again.
struct PressFeedback: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.8 : 1)
    }
}
#endif

/// The main action and its neighbours.
struct ActionButton: ButtonStyle {
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var enabled
    var primary = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.button)
            .foregroundStyle(Color(primary && enabled ? theme.onButton : enabled ? theme.ink : theme.secondary))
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
    var edge: HorizontalAlignment = .leading
    /// Nobody is typing, so a long line ends in an ellipsis.
    var resting = false

    var body: some View {
        TextField("", text: $text, prompt: Text(""), axis: axis)
            .textFieldStyle(.plain).multilineTextAlignment(edge == .trailing ? .trailing : .leading)
            .accessibilityLabel(label).foregroundStyle(resting ? .clear : Color(theme.ink))
            .background(alignment: Alignment(horizontal: edge, vertical: .top)) {
                if text.isEmpty || resting { Text(text.isEmpty ? label : text).foregroundStyle(Color(text.isEmpty ? theme.secondary : theme.ink)).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
            }
    }
}

/// Roc outline user-plus and info (@marcusv/roc, MIT, same notice as LICENSE).
/// Match the cap heights and give the plus room to read at toolbar size.
enum ChatSymbol: View {
    case invite, info

    var body: some View {
        #if os(macOS)
        let size: CGFloat = 18
        #else
        let size: CGFloat = 24
        #endif
        Path { path in
            switch self {
            case .invite:
                path.addEllipse(in: CGRect(x: 5, y: 2.5, width: 9, height: 9))
                path.move(to: CGPoint(x: 2, y: 21.5))
                path.addLine(to: CGPoint(x: 2, y: 20.5))
                path.addRelativeArc(center: CGPoint(x: 8, y: 20.5), radius: 6, startAngle: .degrees(180), delta: .degrees(90))
                path.addRelativeArc(center: CGPoint(x: 11, y: 20.5), radius: 6, startAngle: .degrees(270), delta: .degrees(90))
                path.addLine(to: CGPoint(x: 17, y: 21.5))
                path.move(to: CGPoint(x: 19.5, y: 8))
                path.addLine(to: CGPoint(x: 19.5, y: 13))
                path.move(to: CGPoint(x: 17, y: 10.5))
                path.addLine(to: CGPoint(x: 22, y: 10.5))
            case .info:
                path.addEllipse(in: CGRect(x: 2.5, y: 2.5, width: 19, height: 19))
                path.move(to: CGPoint(x: 12, y: 11.5))
                path.addLine(to: CGPoint(x: 12, y: 16.5))
                path.move(to: CGPoint(x: 12, y: 7.5))
                path.addLine(to: CGPoint(x: 12, y: 7.75))
            }
        }
        .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round))
        .frame(width: 24, height: 24).scaleEffect(size / 24).frame(width: size, height: size)
    }
}

struct ToolButton<Icon: View>: View {
    @Environment(\.theme) private var theme
    let label: String, icon: Icon, action: () -> Void
    init(_ label: String, icon: Icon, action: @escaping () -> Void) { self.label = label; self.icon = icon; self.action = action }
    init(_ label: String, symbol: String, action: @escaping () -> Void) where Icon == Image {
        self.init(label, icon: Image(systemName: symbol), action: action)
    }

    var body: some View {
        Button(action: action) {
            icon.font(.toolSymbol).foregroundStyle(Color(theme.secondary)).frame(width: 28, height: 28).contentShape(Rectangle())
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
    var round = false

    @ViewBuilder func body(content: Content) -> some View {
        styled(content).buttonBorderShape(round ? .circle : .automatic)
    }
    @ViewBuilder private func styled(_ content: Content) -> some View {
        if #available(macOS 26, *), !offscreen {
            if primary {
                content.buttonStyle(.glassProminent).tint(Color(theme.button))
            } else {
                content.buttonStyle(.glass).foregroundStyle(Color(theme.ink))
            }
        } else {
            content.buttonStyle(PlainCapsule(primary: primary, large: large, round: round))
        }
    }

    private struct PlainCapsule: ButtonStyle {
        @Environment(\.theme) private var theme
        @Environment(\.isEnabled) private var enabled
        let primary, large, round: Bool
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(Color(primary && enabled ? theme.onButton : enabled ? theme.ink : theme.secondary))
                .padding(.horizontal, round ? 0 : 16).frame(width: round ? 36 : nil, height: large ? 44 : 36)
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
