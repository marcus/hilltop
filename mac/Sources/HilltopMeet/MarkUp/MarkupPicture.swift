import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The picture with its marks on it, as one picture.
public enum MarkupPicture {
    /// Enough for the closest look at a large photo without holding all of it.
    private static let onScreen = 4096
    private static let largest = 100 << 20

    /// `file` was written beside the place that was asked for, with the ending that fits.
    public struct Flat: Sendable { public var file: URL, width: Int, height: Int }

    /// For marks made without a hand.
    public static func unit(for size: CGSize) -> Double { Mark.unit(for: size) }

    /// Reads a picture to draw on.
    @MainActor public static func open(_ url: URL, markup: Markup = .init()) async throws -> MarkupEditor {
        let read = Task.detached(priority: .userInitiated) { () throws -> (CGImage, CGSize) in
            guard let (source, size) = source(url), let image = image(source, onScreen) else { throw unreadable(url) }
            return (image, size)
        }
        let (image, size) = try await read.value
        return MarkupEditor(picture: image, size: size, markup: markup)
    }

    /// Makes the file that is sent. Only finished pixels go in it: what was hidden or cut away is in no layer, note or small preview.
    /// PNG stays PNG and JPEG stays JPEG. Anything else becomes PNG.
    public static func flatten(_ picture: URL, _ markup: Markup, firstNumber: Int = 1, to: URL) async throws -> Flat {
        try await Task.detached(priority: .userInitiated) {
            guard let (source, size) = source(picture), let image = image(source, Int(max(size.width, size.height))),
                  let made = draw(image, size, markup, firstNumber: firstNumber, scale: 1) else { throw unreadable(picture) }
            var type = CGImageSourceGetType(source).flatMap { UTType($0 as String) } == .jpeg ? UTType.jpeg : .png
            var file = try write(made, type, source, to)
            if type == .png, try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 > largest {
                try FileManager.default.removeItem(at: file)
                type = .jpeg; file = try write(made, type, source, to)
            }
            return Flat(file: file, width: made.width, height: made.height)
        }.value
    }

    /// `scale` is how many pixels to make of each one in the picture.
    static func draw(_ image: CGImage, _ size: CGSize, _ markup: Markup, firstNumber: Int, scale: Double) -> CGImage? {
        let area = markup.area(of: size), w = max(Int((area.width * scale).rounded()), 1), h = max(Int((area.height * scale).rounded()), 1)
        let clear = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: (clear ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue) else { return nil }
        // From the top left, as the marks are.
        c.translateBy(x: 0, y: Double(h)); c.scaleBy(x: scale, y: -scale); c.translateBy(x: -area.minX, y: -area.minY)
        c.interpolationQuality = .high
        c.drawUpright(image, in: CGRect(origin: .zero, size: size))
        c.setLineCap(.round); c.setLineJoin(.round)
        let numbers = markup.numbers
        for m in markup.marks {
            for part in MarkShape.parts(m, label: firstNumber + (numbers.firstIndex(of: m.id) ?? 0)) {
                if let (image, at) = part.picture { c.drawUpright(image, in: at); continue }
                let color = CGColor.hex(part.color)
                c.addPath(part.path); c.setFillColor(color); c.setStrokeColor(color); c.setLineWidth(part.line)
                c.drawPath(using: part.filled ? part.line > 0 ? .fillStroke : .fill : .stroke)
            }
        }
        return c.makeImage()
    }

    private static func source(_ url: URL) -> (CGImageSource, CGSize)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = about[kCGImagePropertyPixelWidth] as? Int, let h = about[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
        let turned = (about[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return (source, turned ? CGSize(width: h, height: w) : CGSize(width: w, height: h))
    }
    /// The right way up.
    private static func image(_ source: CGImageSource, _ most: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: most] as CFDictionary)
    }
    /// Of what the camera noted, only the time is kept, as when a photo is added.
    private static func write(_ image: CGImage, _ type: UTType, _ source: CGImageSource, _ to: URL) throws -> URL {
        let ends = type == .jpeg ? ["jpg", "jpeg"] : ["png"]
        let file = ends.contains(to.pathExtension.lowercased()) ? to : to.deletingPathExtension().appendingPathExtension(ends[0])
        var keep: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.92]
        let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        if let taken = (about?[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] as? String {
            keep[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: taken]
        }
        guard let out = CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(out, image, keep as CFDictionary)
        guard CGImageDestinationFinalize(out) else { throw CocoaError(.fileWriteUnknown) }
        return file
    }
    private static func unreadable(_ url: URL) -> ChatProblem { ChatProblem(code: "no_file", message: "Hilltop can’t read \(url.lastPathComponent.printable()).") }
}

extension MarkupEditor {
    /// What shows now, for the way in and out. Quick, and drawn as the sent file is.
    public func still(maxPixels: Int) -> CGImage? {
        MarkupPicture.draw(picture, size, markup, firstNumber: firstNumber, scale: min(1, Double(maxPixels) / max(area.width, area.height, 1)))
    }
}

extension CGColor {
    static func hex(_ c: UInt32) -> CGColor { CGColor(srgbRed: Double(c >> 16 & 255) / 255, green: Double(c >> 8 & 255) / 255, blue: Double(c & 255) / 255, alpha: 1) }
}

private extension CGContext {
    /// The marks count from the top, and pictures are drawn from the bottom.
    func drawUpright(_ image: CGImage, in r: CGRect) {
        saveGState(); translateBy(x: r.minX, y: r.maxY); scaleBy(x: 1, y: -1)
        draw(image, in: CGRect(origin: .zero, size: r.size)); restoreGState()
    }
}
