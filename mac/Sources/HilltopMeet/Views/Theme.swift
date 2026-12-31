import SwiftUI
#if os(macOS)
import AppKit
import Combine
#endif

/// Clear Day. Plain hex values, so the palette can be quoted and its contrast tested.
public struct Theme: Sendable {
    public let page, sidebar, field, selection, ink, secondary, accent, button, code, divider, outline, control, alert: UInt32
    /// Code has three colors of its own, and the rest is ink.
    public let codeString, codeNumber, codeWord: UInt32
    /// Behind lines that came and lines that went. Red stays for trouble.
    public let codeAdded, codeRemoved: UInt32

    public static let light = Theme(page: 0xFFFFFF, sidebar: 0xEFF6FD, field: 0xFFFFFF, selection: 0xCFE4FA, ink: 0x15202C, secondary: 0x526173,
                                    accent: 0x0F58B3, button: 0x165DC3, code: 0xEFF5FC, divider: 0xDCE4EC, outline: 0x8494A5, control: 0xE6EDF5, alert: 0xB3261E,
                                    codeString: 0x1C6B45, codeNumber: 0x8A4B00, codeWord: 0x7A3391, codeAdded: 0xD6F0DF, codeRemoved: 0xF8E6D8)
    public static let dark = Theme(page: 0x15191F, sidebar: 0x1C232C, field: 0x2A333E, selection: 0x2B4766, ink: 0xEFF3F7, secondary: 0xA9B5C2,
                                   accent: 0x79B8FF, button: 0x1962C4, code: 0x1C2632, divider: 0x2D3540, outline: 0x6B7887, control: 0x303A46, alert: 0xFF9B90,
                                   codeString: 0x93D6AE, codeNumber: 0xF0BF80, codeWord: 0xD9AEEC, codeAdded: 0x1B4030, codeRemoved: 0x43301F)

    #if os(macOS)
    var type = MacType()
    #else
    var type: Font.Type { Font.self }
    #endif

    /// Letters on a tile and the check in a circle. They follow the size of those, not that of the text.
    static func letters(on tile: CGFloat) -> Font { .system(size: tile * 0.4, weight: .semibold) }
    static func check(in circle: CGFloat) -> Font { .system(size: circle * 0.5, weight: .bold) }
    static func close(in circle: CGFloat) -> Font { .system(size: circle * 0.5, weight: .medium) }
    /// Behind the letters of a group, which are white in light and dark.
    static let tiles: [UInt32] = [0xC44A1C, 0x7350D8, 0x0B7D70, 0x2F6FBF, 0xB93A78, 0x966000, 0x2E7D43, 0x4C5BC4]
    /// What the command and everyone's apps call them, in the same order.
    static let tileNames = ["orange", "purple", "teal", "blue", "pink", "brown", "green", "indigo"]

    /// Words and symbols on a blue button, in both.
    let onButton: UInt32 = 0xFFFFFF
    let destructiveButton: UInt32 = 0xB3261E
    /// Over a picture, whatever is in it.
    let onPicture: UInt32 = 0xFFFFFF, overPicture: UInt32 = 0x000000
    /// Scannable QR codes always use black on white, even in dark mode.
    public let qrDark: UInt32 = 0x000000
    public let qrLight: UInt32 = 0xFFFFFF

    /// Code has a color that stands out from what it is on.
    func code(_ code: UInt32) -> Theme {
        Theme(page: page, sidebar: sidebar, field: field, selection: selection, ink: ink, secondary: secondary, accent: accent, button: button, code: code,
              divider: divider, outline: outline, control: control, alert: alert, codeString: codeString, codeNumber: codeNumber, codeWord: codeWord, codeAdded: codeAdded, codeRemoved: codeRemoved)
    }
    /// A card has the color of code. In a thread that is the page's.
    var onCard: Theme { code(code == page ? sidebar : page) }
    /// A choice on it has the page's.
    var onChoice: Theme { code(code == page ? sidebar : code) }
}

#if os(macOS)
/// SwiftUI doesn't connect Dynamic Type to Accessibility > Display > Text Size on Mac.
/// Keep the system preference in one place and leave it untouched. A missing or
/// unrecognized preference gives Hilltop its usual type.
private extension UserDefaults {
    @objc dynamic var FontSizeCategory: [String: String]? { dictionary(forKey: "FontSizeCategory") as? [String: String] }
}

/// The size macOS has for text, as it is now.
@MainActor @Observable final class SystemType {
    static let shared = SystemType()
    private(set) var type = MacType()
    @ObservationIgnored private let accessibility = UserDefaults(suiteName: "com.apple.universalaccess") ?? .standard
    @ObservationIgnored private var listening: Set<AnyCancellable> = []

    private init() {
        look()
        let app = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification).map { _ in }
        let display = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification).map { _ in }
        accessibility.publisher(for: \.FontSizeCategory).map { _ in }.merge(with: app, display).receive(on: RunLoop.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.look() } }.store(in: &listening)
    }
    private func look() {
        let now = MacType(category: accessibility.FontSizeCategory?["global"])
        if now != type { type = now }
    }
}

struct MacType: Equatable, Sendable {
    let scale: CGFloat
    init(category: String? = nil) {
        let points: [String: CGFloat] = ["XXXS": 9, "XXS": 10, "XS": 11, "S": 12, "M": 13, "L": 14, "XL": 15,
                                         "XXL": 16, "XXXL": 17, "AX1": 20, "AX2": 24, "AX3": 29, "AX4": 35, "AX5": 42]
        scale = (points[category ?? ""] ?? 13) / 13
    }

    /// The same with Hilltop's own size on top, no smaller or larger than macOS itself goes.
    func stepped(_ step: Int) -> MacType { MacType(scale: min(max(scale * TextStep.scale(step), 9 / 13), 42 / 13)) }
    private init(scale: CGFloat) { self.scale = scale }

    /// The next step that can be seen, or nil at the end.
    func next(_ way: Int, from step: Int) -> Int? {
        let next = min(max(step, TextStep.all.lowerBound), TextStep.all.upperBound) + way
        return TextStep.all.contains(next) && stepped(next) != stepped(step) ? next : nil
    }

    // SwiftUI can also supply an explicit size, for example in previews.
    init(size: DynamicTypeSize, system: MacType) {
        switch size {
        case .xSmall: self.init(category: "XXS")
        case .small: self.init(category: "XS")
        case .medium: self.init(category: "S")
        case .large: self = system
        case .xLarge: self.init(category: "XL")
        case .xxLarge: self.init(category: "XXL")
        case .xxxLarge: self.init(category: "XXXL")
        case .accessibility1: self.init(category: "AX1")
        case .accessibility2: self.init(category: "AX2")
        case .accessibility3: self.init(category: "AX3")
        case .accessibility4: self.init(category: "AX4")
        case .accessibility5: self.init(category: "AX5")
        @unknown default: self = system
        }
    }

    // Reading and writing use the full scale. Chrome grows more slowly at the extremes.
    var chrome: CGFloat { scale.squareRoot() }
    var sheetWidth: CGFloat { min(600, 420 * max(1, chrome)) }
    var textSize: CGFloat { 13.5 * scale }
    var lineSpacing: CGFloat { 3 * chrome }
    var message: Font { .system(size: textSize) }
    var name: Font { .system(size: textSize, weight: .semibold) }
    var heading: Font { .system(size: 15 * scale, weight: .semibold) }
    /// Over several questions, and of an announcement.
    var cardTitle: Font { .system(size: 18 * scale, weight: .semibold) }
    var chatTitle: Font { .system(size: 15 * chrome, weight: .semibold) }
    var panelTitle: Font { .system(size: 18 * chrome, weight: .semibold) }
    var screenTitle: Font { .system(size: 26 * chrome, weight: .semibold) }
    var screenControl: Font { .system(size: 15 * chrome) }
    var control: Font { .system(size: 13 * chrome) }
    var button: Font { .system(size: 13 * chrome, weight: .medium) }
    var secondaryText: Font { .system(size: 12 * chrome) }
    var detail: Font { .system(size: 11 * chrome) }
    var code: Font { .system(size: 12 * scale, design: .monospaced) }
    var formatSymbol: Font { .system(size: 13 * min(chrome, 1.2), weight: .medium) }
    var toolSymbol: Font { .system(size: 15 * min(chrome, 1.35)) }
    var smallSymbol: Font { .system(size: 10 * chrome) }

    var writing: WritingLook.Fonts {
        .init(message: .systemFont(ofSize: textSize), name: .systemFont(ofSize: textSize, weight: .semibold),
              heading: .systemFont(ofSize: 15 * scale, weight: .semibold),
              code: .monospacedSystemFont(ofSize: 12 * scale, weight: .regular),
              codeBold: .monospacedSystemFont(ofSize: 12 * scale, weight: .semibold),
              quoteMark: .systemFont(ofSize: 18 * scale, weight: .semibold), scale: scale, digit: 8)
    }
}
#else
/// The same names on the iPhone, as the system's text styles, so words follow the size someone chose.
extension Font {
    static let message = Font.body
    static let name = Font.body.weight(.semibold)
    static let heading = Font.headline
    static let cardTitle = Font.title3.weight(.semibold)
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
    #if os(macOS)
    @Entry var macType = MacType()
    @Entry var textStep = 0
    #endif
    // Resolve at the point of use, including presentations with their own environment.
    // The Mac thread panel can still supply its own code background.
    var theme: Theme {
        get {
            var palette = self[ThemeKey.self] ?? (colorScheme == .dark ? Theme.dark : .light)
            #if os(macOS)
            palette.type = macType
            #endif
            return palette
        }
        set { self[ThemeKey.self] = newValue }
    }
}

/// Follows the window's appearance. Apply once at the top of a window.
public struct Themed: ViewModifier {
    @Environment(\.theme) private var theme
    #if os(macOS)
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.textStep) private var step
    private var type: MacType { MacType(size: size, system: SystemType.shared.type).stepped(step) }
    #endif
    public init() {}
    public func body(content: Content) -> some View {
        content.tint(Color(theme.accent))
            #if os(macOS)
            .font(type.control)
            .environment(\.macType, type)
            #endif
    }
}

/// These labels already use the secondary color when disabled. PlainButtonStyle dims them again.
struct PressFeedback: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.96 : 1)
    }
}

/// The main action and its neighbours.
struct ActionButton: ButtonStyle {
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var enabled
    var primary = true
    var height: CGFloat = 32
    var round = false

    func makeBody(configuration: Configuration) -> some View {
        let fill = configuration.role == .destructive ? theme.destructiveButton : theme.button
        return configuration.label
            .font(theme.type.button)
            .foregroundStyle(Color(primary && enabled ? theme.onButton : enabled ? theme.ink : theme.secondary))
            .padding(.horizontal, round ? 0 : 16).padding(.vertical, 6)
            .frame(minWidth: round ? height : nil, minHeight: height)
            .background(Color(primary && enabled ? fill : theme.control), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

/// Keep the surface behind typed words stable, even over the welcome painting.
struct FieldSurface: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    let focused: Bool

    func body(content: Content) -> some View {
        content
            .background {
                Capsule().fill(Color(focused ? theme.accent : theme.outline))
                Capsule().fill(Color(theme.field)).padding(focused || contrast == .increased ? 2 : 1)
            }
            .contentShape(Capsule())
    }
}

/// A text field whose placeholder is dark enough to read. The system's own is too faint on these colors.
struct PlainField: View {
    @Environment(\.theme) private var theme
    let label: String
    @Binding var text: String
    var secure = false
    var axis: Axis = .horizontal
    var edge: HorizontalAlignment = .leading
    /// Nobody is typing, so a long line ends in an ellipsis.
    var resting = false

    var body: some View {
        Group {
            if secure { SecureField("", text: $text, prompt: Text("")) }
            else { TextField("", text: $text, prompt: Text(""), axis: axis) }
        }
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
        let size: CGFloat = 17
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
            icon.modifier(Becomes(value: label)).font(theme.type.toolSymbol).foregroundStyle(Color(theme.secondary)).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

#if os(macOS)
/// Circular Liquid Glass toolbar button for the top row of the sidebar and chat.
struct HeaderButton<Icon: View>: View {
    let label: String, icon: Icon, active: Bool, action: () -> Void
    init(_ label: String, icon: Icon, active: Bool = false, action: @escaping () -> Void) {
        self.label = label; self.icon = icon; self.active = active; self.action = action
    }
    init(_ label: String, symbol: String, active: Bool = false, action: @escaping () -> Void) where Icon == Image {
        self.init(label, icon: Image(systemName: symbol), active: active, action: action)
    }

    var body: some View {
        Button(action: action) { HeaderSymbol(icon: icon, active: active) }
            .buttonStyle(PressFeedback())
            .help(label)
            .accessibilityLabel(label)
            .accessibilityAddTraits(active ? .isSelected : [])
            .modifier(HeaderCircle(active: active))
    }
}

/// What such a button shows, for one that opens a menu too.
struct HeaderSymbol<Icon: View>: View {
    @Environment(\.theme) private var theme
    let icon: Icon, active: Bool
    var body: some View {
        icon.font(theme.type.toolSymbol.weight(.medium)).foregroundStyle(Color(active ? theme.accent : theme.ink)).frame(width: 36, height: 36).contentShape(Circle())
    }
}
struct HeaderCircle: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.offscreen) private var offscreen
    @Environment(\.accessibilityReduceTransparency) private var solid
    let active: Bool
    func body(content: Content) -> some View {
        if #available(macOS 26, *), !offscreen, !solid {
            content.glassEffect(
                active ? .regular.tint(Color(theme.accent).opacity(0.18)).interactive() : .regular.interactive(),
                in: Circle()
            )
        } else {
            content
                .background(Color(active ? theme.selection : theme.control), in: Circle())
                .overlay {
                    Circle().strokeBorder(Color(active ? theme.accent : theme.outline).opacity(active ? 0.55 : 0.35), lineWidth: 0.75)
                }
        }
    }
}
#endif

// Offscreen views have no window compositor to draw Liquid Glass.
private struct Offscreen: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    public var offscreen: Bool { get { self[Offscreen.self] } set { self[Offscreen.self] = newValue } }
}

/// Glass can lighten a tint and dim a label in an inactive window. Keep the
/// foreground and its fill together on primary and disabled buttons.
struct FloatingButton: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.offscreen) private var offscreen
    @Environment(\.isEnabled) private var enabled
    var primary = false
    var large = false
    var round = false

    @ViewBuilder func body(content: Content) -> some View {
        #if os(macOS)
        let height: CGFloat = large ? 44 : 36
        #else
        let height: CGFloat = round ? 44 : 50
        #endif
        if #available(macOS 26, *), !offscreen, enabled, !primary, round {
            content.buttonStyle(.glass).buttonBorderShape(.circle).foregroundStyle(Color(theme.ink))
        } else {
            content.buttonStyle(ActionButton(primary: primary, height: height, round: round))
        }
    }
}

/// Move only the part that changed. Keep an explicit, instant path for Reduce Motion.
struct Motion {
    let reduced: Bool
    var quick: Animation? { reduced ? nil : .easeOut(duration: 0.16) }
    var slide: Animation? { reduced ? nil : .spring(Self.glide) }
    /// The same for what moves by itself, a frame at a time.
    static let glide = Spring.smooth(duration: 0.24)
    /// A picture that fills the window from a small place. It has further to go.
    var grow: Animation? { reduced ? nil : .smooth(duration: 0.32) }
    /// The tint on a message you went to, which has done its work by then. In the time of the others your eye would follow it out.
    var leave: Animation? { reduced ? nil : .easeOut(duration: 0.6) }
    var rise: AnyTransition { reduced ? .identity : .opacity.combined(with: .offset(y: 7)) }
}

extension EnvironmentValues {
    var motion: Motion { Motion(reduced: accessibilityReduceMotion) }
}

extension MarkColor {
    /// White on a white bar and black on a black one can't be seen without a line around them.
    var needsEdge: Bool { self == .white || self == .black }
}
