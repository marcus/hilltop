import Foundation
import Combine

/// One in-memory preview and its exact input. Replacing or closing a preview invalidates
/// outstanding responses, so an older file or link can never become the Connect target.
@MainActor
public final class InvitationReview: ObservableObject {
    @Published public private(set) var preview: InvitationPreview?
    @Published public private(set) var loading = false
    @Published public private(set) var error: String?
    public private(set) var invitation: Data?
    private var revision = UUID()

    public init(preview: InvitationPreview? = nil) { self.preview = preview }

    public func clear() {
        revision = UUID()
        invitation = nil
        preview = nil
        error = nil
        loading = false
    }

    public func refuse(_ message: String) {
        clear()
        error = message
    }

    public func load(_ data: Data, using helper: HelperClient) async {
        clear()
        guard !data.isEmpty, data.count <= 16384 else {
            error = "Choose an invitation file or paste a private invitation link."
            return
        }
        let request = revision
        loading = true
        do {
            let result = try await helper.preview(invitation: data)
            guard revision == request else { return }
            invitation = data
            preview = result
        } catch {
            guard revision == request else { return }
            self.error = error.localizedDescription
        }
        loading = false
    }
}
