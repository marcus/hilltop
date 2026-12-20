import SwiftUI

/// Solid page behind a title and behind what floats at the bottom of a screen that scrolls.
/// iOS only blurs the words that pass there, and they stay readable behind ours.
struct SolidEdges: ViewModifier {
    let page: Color
    /// How far something at the bottom reaches above the room iOS keeps for it.
    var lift: CGFloat = 0
    /// Leave false on chats so messages scroll behind the Liquid Glass top bar.
    var top = true
    private static let fade: CGFloat = 8

    func body(content: Content) -> some View {
        content
            .scrollEdgeEffectHidden(true, for: top ? .vertical : .bottom)
            .scrollEdgeEffectStyle(top ? nil : .soft, for: .top)
            .contentMargins(.bottom, lift > 0 ? lift : nil, for: .scrollContent)
            .overlay {
                GeometryReader { space in
                    // Placed from the room that is left between them. With the keyboard up that can be less than the edges are tall.
                    let edge = space.safeAreaInsets, width = space.size.width + edge.leading + edge.trailing
                    if top {
                        VStack(spacing: 0) {
                            page.frame(height: edge.top)
                            LinearGradient(colors: [page, page.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                        }
                        .frame(width: width).offset(x: -edge.leading, y: -edge.top)
                    }
                    if edge.bottom > 0 {
                        VStack(spacing: 0) {
                            LinearGradient(colors: [page.opacity(0), page], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                            page.frame(height: edge.bottom + lift)
                        }
                        .frame(width: width).offset(x: -edge.leading, y: space.size.height - lift - Self.fade)
                    }
                }.allowsHitTesting(false).accessibilityHidden(true)
            }
    }
}
