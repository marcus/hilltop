import CoreGraphics
import Foundation

/// What someone drew on a picture: marks in the order they were made, and the part to keep.
/// In the picture's own pixels, the right way up, from its top left corner. The picture itself is never changed.
public struct Markup: Codable, Equatable, Sendable {
    public var marks: [Mark] = []
    public var crop: CGRect?
    public init(marks: [Mark] = [], crop: CGRect? = nil) { self.marks = marks; self.crop = crop }

    public var isEmpty: Bool { marks.isEmpty && crop == nil }
    /// The part that is kept.
    func area(of picture: CGSize) -> CGRect { crop ?? CGRect(origin: .zero, size: picture) }
    /// Of the picture that is sent, in pixels.
    public func size(of picture: CGSize) -> CGSize { area(of: picture).size }
    /// Numbered marks in order. What they say comes from their place here, so taking one away leaves no gap.
    public var numbers: [Mark.ID] { marks.filter { $0.kind == .number }.map(\.id) }
}

/// Saved with a draft, and read back by later versions. So anything added here is optional, names stay, and a new width goes at the end.
public struct Mark: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case pen, line, arrow, box, oval, text, number, hide }

    public var id = UUID()
    public var kind: Kind
    public var color = MarkColor.red
    public var width = MarkWidth.medium
    /// Pixels to one step of width. It comes from the size of the picture, so a mark looks the same on a small screenshot and a large photo.
    public var unit: Double
    /// Pen: the way it went. Line and arrow: both ends. Box, oval and hide: two opposite corners. Text: its top left. Number: its middle.
    public var points: [CGPoint]
    /// How hard an Apple Pencil pressed at each point, from 0 to 1.
    public var pressure: [Double]?
    /// How far the middle of a line or arrow is pulled, as parts of its length: along it, and across.
    public var bend: CGPoint?
    public var text: String?

    public init(_ kind: Kind, color: MarkColor = .red, width: MarkWidth = .medium, unit: Double, points: [CGPoint], text: String? = nil) {
        self.kind = kind; self.color = color; self.width = width; self.unit = unit; self.points = points; self.text = text
    }

    /// About one point on screen when the whole picture shows in a window of a usual size.
    public static func unit(for size: CGSize) -> Double {
        let short = min(size.width, size.height)
        return max(min(1, short / 120), (size.width * size.height / 576_000).squareRoot())
    }
}

public enum MarkTool: String, CaseIterable, Sendable {
    case pen, arrow, shape, text, number, hide, crop
    public var name: String {
        switch self {
        case .pen: "Pen"; case .arrow: "Arrow"; case .shape: "Shape"; case .text: "Text"; case .number: "Number"; case .hide: "Hide"; case .crop: "Crop"
        }
    }
}

public enum MarkWidth: Int, CaseIterable, Codable, Sendable {
    case thin, medium, thick
    public var name: String { switch self { case .thin: "Thin"; case .medium: "Medium"; case .thick: "Thick" } }
    var line: Double { switch self { case .thin: 3; case .medium: 5; case .thick: 9 } }
    var text: Double { switch self { case .thin: 17; case .medium: 23; case .thick: 34 } }
    var number: Double { switch self { case .thin: 12; case .medium: 16; case .thick: 23 } }
}

/// The same in light and dark, because the picture that is sent has only one look.
public enum MarkColor: String, CaseIterable, Codable, Sendable {
    case red, yellow, green, blue, black, white
    public var name: String { rawValue.capitalized }
    public var hex: UInt32 {
        switch self {
        case .red: 0xE5322D; case .yellow: 0xFFC81F; case .green: 0x1E8E4A; case .blue: 0x1B6FE0; case .black: 0x15191F; case .white: 0xFFFFFF
        }
    }
    /// Around a mark and for words on it, so that it can be read on any picture.
    public var edge: UInt32 { self == .yellow || self == .white ? 0x15191F : 0xFFFFFF }
}
