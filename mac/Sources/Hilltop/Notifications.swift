import AppKit
import HilltopMeet
import UserNotifications

@MainActor final class Notifications: SystemNotifications {
    private let openWindow: () -> Void

    init(store: ChatStore, openWindow: @escaping () -> Void) {
        self.openWindow = openWindow
        super.init(store: store, options: [.alert, .sound])
    }

    override func open(_ chat: Chat.ID, thread: Message.ID?) {
        super.open(chat, thread: thread)
        comeForward()
    }
    override func comeForward() {
        openWindow()
        NSApp.activate()
    }
}
