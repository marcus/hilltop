import SwiftUI

/// Asks once before a message of yours is deleted for everyone.
struct AsksToDelete: ViewModifier {
    @Bindable var store: ChatStore
    func body(content: Content) -> some View {
        content.alert("Delete this message?", isPresented: Binding { store.deleting != nil } set: { if !$0 { store.deleting = nil } }, presenting: store.deleting) { m in
            Button("Delete", role: .destructive) { store.delete(m) }
            Button("Cancel", role: .cancel) {}
        } message: { m in Text((m.replies?.count ?? 0) > 0 ? "It will be gone for everyone here. The replies to it stay." : "It will be gone for everyone here.") }
    }
}
