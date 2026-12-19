import SwiftUI

extension ForEach where Data == Range<Int>, ID == Int, Content: View {
    /// For a loop inside `ViewThatFits`. SwiftUI asks for those views while it measures, sometimes away from the main thread,
    /// and Swift ends the app when a closure from a view's body runs there. So these are made at once, with the rest of the body.
    nonisolated init<Items: Sequence>(atOnce items: Items, @ViewBuilder content: (Items.Element) -> Content) {
        let made = items.map(content)
        self.init(made.indices, id: \.self) { made[$0] }
    }
}
