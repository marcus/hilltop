import SwiftUI

/// Solid page behind a title and behind what floats at the bottom of a screen that scrolls.
/// iOS only blurs the words that pass there, and they stay readable behind ours.
struct SolidEdges: ViewModifier {
    let page: Color
    /// How far something at the bottom reaches above the room iOS keeps for it.
    var lift: CGFloat = 0
    private static let fade: CGFloat = 8

    func body(content: Content) -> some View {
        content.scrollEdgeEffectHidden(true, for: .vertical).contentMargins(.bottom, lift > 0 ? lift : nil, for: .scrollContent).overlay {
            GeometryReader { space in
                VStack(spacing: 0) {
                    page.frame(height: space.safeAreaInsets.top)
                    LinearGradient(colors: [page, page.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                    Spacer(minLength: 0)
                    if space.safeAreaInsets.bottom > 0 {
                        LinearGradient(colors: [page.opacity(0), page], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                        page.frame(height: space.safeAreaInsets.bottom + lift)
                    }
                }.ignoresSafeArea()
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
