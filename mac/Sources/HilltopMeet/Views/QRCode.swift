import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Crisp, camera-scannable QR code rendered via CoreImage with nearest-neighbor scaling
/// and a bright white quiet zone in BOTH light and dark appearances.
public struct QRCodeView: View {
    @Environment(\.theme) private var theme
    public let text: String
    public var size: CGFloat = 188
    public var label: String = "QR pairing code"

    public init(text: String, size: CGFloat = 188, label: String = "QR pairing code") {
        self.text = text
        self.size = size
        self.label = label
    }

    public var body: some View {
        Group {
            if let image = Self.makeImage(for: text) {
                #if os(macOS)
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                #else
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                #endif
            } else {
                Image(systemName: "qrcode")
                    .font(theme.type.screenTitle)
                    .foregroundStyle(Color(theme.qrDark))
            }
        }
        .frame(width: size, height: size)
        .padding(16)
        .background(Color(theme.qrLight), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(theme.outline).opacity(0.25), lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    #if os(macOS)
    static func makeImage(for text: String) -> NSImage? {
        guard let cg = makeCGImage(for: text) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
    #else
    static func makeImage(for text: String) -> UIImage? {
        guard let cg = makeCGImage(for: text) else { return nil }
        return UIImage(cgImage: cg)
    }
    #endif

    private static let context = CIContext()

    static func makeCGImage(for text: String) -> CGImage? {
        guard !text.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        return context.createCGImage(scaled, from: scaled.extent)
    }
}
