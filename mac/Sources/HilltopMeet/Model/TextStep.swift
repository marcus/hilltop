import Foundation

/// How far someone has gone from the usual text size with View > Make Text Bigger and Make Text Smaller. Zero is Actual Size.
/// It multiplies the size macOS has for the app, and leaves that alone.
enum TextStep {
    private static let smaller: [CGFloat] = [0.9, 0.8], bigger: [CGFloat] = [1.15, 1.3, 1.5, 1.75, 2]
    static let all = -smaller.count...bigger.count

    static func scale(_ step: Int) -> CGFloat {
        let step = min(max(step, all.lowerBound), all.upperBound)
        return step == 0 ? 1 : step > 0 ? bigger[step - 1] : smaller[-step - 1]
    }
}
