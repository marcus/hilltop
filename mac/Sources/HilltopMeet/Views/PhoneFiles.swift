#if os(iOS)
import SwiftUI
import UIKit

// What the pictures and files in a chat need on an iPhone. The Mac's side of it is in MessageFiles and Handover.

/// One picture among those of a chat or a thread.
struct PicturePage: Hashable { let message: Message.ID, file: Attachment.ID }

/// A picture grows out of its place in the chat, and goes back there.
private struct PicturePlaces: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }
extension EnvironmentValues {
    var picturePlaces: Namespace.ID? { get { self[PicturePlaces.self] } set { self[PicturePlaces.self] = newValue } }
}

struct GrowsInto: ViewModifier {
    @Environment(\.picturePlaces) private var places
    let message: Message.ID, file: Attachment.ID
    func body(content: Content) -> some View {
        if let places { content.matchedTransitionSource(id: PicturePage(message: message, file: file), in: places) { $0.clipShape(.rect(cornerRadius: 12, style: .continuous)) } } else { content }
    }
}

/// What can be done with a picture or a file you hold.
struct FileChoices: View {
    @Environment(\.inThread) private var thread
    let store: ChatStore, file: Attachment, message: Message
    var body: some View {
        if let chat = store.selected, message.canReact(in: chat) { ReactRow(store: store, message: message, thread: thread) }
        if store.canMakeReaction(file, of: message) {
            Button("Make Reaction", systemImage: "face.smiling") { store.makeReaction(file, of: message, in: thread) }
        }
        if thread == nil, message.pos != nil, store.selected?.isActive == true {
            Button("Reply in Thread", systemImage: "arrowshape.turn.up.left") { store.reply(to: message.id) }
        }
        if message.failed?.isEmpty == false { Unsent(store: store, message: message) }
        #if !SHARING
        Button("Share", systemImage: "square.and.arrow.up") { store.share(file, of: message) }
        if file.isPicture { Button("Copy", systemImage: "doc.on.doc") { store.copy(file, of: message) } }
        #endif
    }
}

/// For a message that couldn't be sent.
struct Unsent: View {
    let store: ChatStore, message: Message
    var body: some View {
        Button("Try Again", systemImage: "arrow.clockwise") { store.sendAgain(message) }
        Button("Delete", systemImage: "trash", role: .destructive) { store.delete(unsent: message) }
    }
}

// The share extension has no chats on screen, and iOS gives it no window to look through.
#if !SHARING
extension ChatStore {
    /// iOS's own sheet, which can save a picture to Photos and any file to Files.
    func share(_ file: Attachment, of message: Message) {
        Task {
            guard let url = await files.copy(file, of: message) else { return }
            let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }?.keyWindow
            var top = window?.rootViewController
            while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
            let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            // An iPad shows it as a popover, and that needs a place to point at. Without one it stops the app.
            if let view = top?.view {
                sheet.popoverPresentationController?.sourceView = view
                sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.minX + 40, y: view.safeAreaInsets.top + 40, width: 1, height: 1)
            }
            top?.present(sheet, animated: true)
        }
    }
    /// The fresh copy that is on screen, not the file someone else made. That one is for sharing.
    func copy(_ file: Attachment, of message: Message) {
        Task {
            let image = (try? await files.large(file, of: message)) ?? files.images[file.id]
            if let image { UIPasteboard.general.image = UIImage(cgImage: image) }
        }
    }
}
#endif
#endif
