import SwiftUI
import HilltopCore

/// Safe text only. Private invitation input and verification words never use this modifier.
private struct RememberText: ViewModifier {
    @EnvironmentObject private var model: InboxModel
    @Binding var text: String
    let field: UIState.Field
    let scope: String
    func body(content: Content) -> some View {
        content
            .onAppear { text = model.field(field, scope: scope, fallback: text) }
            .onChange(of: text) { _, value in model.setField(value, field, scope: scope) }
    }
}
extension View {
    func remember(_ text: Binding<String>, _ field: UIState.Field, scope: String = "") -> some View {
        modifier(RememberText(text: text, field: field, scope: scope))
    }
}
