import SwiftUI

/// The same two paths in the last sunlight and in the blue hour.
struct Valley: View {
    static let dayLink: UInt32 = 0x0D509F
    static let nightLink: UInt32 = 0xA5D3FF
    let dark: Bool

    struct Painting {
        let sky: CGImage?
        let hills: CGImage?

        init(_ time: String) {
            // The packaged app ships the four WebPs directly in Contents/Resources.
            // Previews, tests and swift run read them from the source folder.
            var folder = Bundle.main.resourceURL
            #if DEBUG
            if Bundle.main.bundleURL.pathExtension != "app" {
                folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Art")
            }
            #endif
            func load(_ name: String) -> CGImage? {
                guard let url = folder?.appendingPathComponent("\(name)-\(time).webp"),
                      let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                return CGImageSourceCreateImageAtIndex(source, 0, nil)
            }
            sky = load("sky")
            hills = load("valley")
        }
    }

    static let day = Painting("day")
    static let night = Painting("night")

    var body: some View {
        GeometryReader { frame in
            let size = frame.size
            let painting = dark ? Self.night : Self.day
            ZStack(alignment: .bottom) {
                Color(dark ? 0x091636 : 0xFFE5BE)
                if let sky = painting.sky, let hills = painting.hills {
                    let aspect = CGFloat(hills.width) / CGFloat(hills.height)
                    let height = max(1, min(size.height * 0.67, size.height - 208, size.width * 1.18 / aspect))
                    Image(decorative: sky, scale: 1).resizable().interpolation(.high)
                        .opacity(dark ? 0.72 : 1)
                        .frame(width: size.width, height: max(0, size.height - height * 0.78))
                        .frame(height: size.height, alignment: .top)
                    panorama(hills, height: height, width: max(size.width, height * aspect))
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .accessibilityHidden(true)
    }

    private func panorama(_ image: CGImage, height: CGFloat, width: CGFloat) -> some View {
        // Crop only the outer orchards on tall windows. On panoramic screens
        // open up the distant river between the houses, keeping both homes
        // and the sun at the scale of the foreground.
        let scale = CGFloat(image.height) / height
        let edge = CGFloat(image.width) * 0.32 / scale
        return Image(decorative: image, scale: scale)
            .resizable(capInsets: EdgeInsets(top: 0, leading: edge, bottom: 0, trailing: edge))
            .interpolation(.high)
            .frame(width: width, height: height)
            .mask(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.20)))
    }
}
