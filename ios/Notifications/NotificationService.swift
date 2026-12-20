import UserNotifications

final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
    // Expiration can race the command or Notification Center. Only one can take the request.
    private let lock = NSLock()
    private var pending: (UNNotificationContent, (UNNotificationContent) -> Void)?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        guard let tag = request.content.userInfo["t"] as? String,
              let folder = sharedContainer?.appendingPathComponent("Hilltop") else { return contentHandler(request.content) }
        lock.withLock { pending = (request.content, contentHandler) }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let data = runCommand(["--profile", folder.appendingPathComponent("profile").path, "--json", "push", "wake", "--tag", tag])
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            guard let view = try? decoder.decode(PushWakeView.self, from: data) else { return finish() }
            let sound = NotificationSound.saved(in: folder.appendingPathComponent("app/window.json"))
            UNUserNotificationCenter.current().getDeliveredNotifications { [self] delivered in
                finish { original in
                    let notice = view.notification(original, delivered: delivered.map(\.request), sound: sound)
                    if !notice.remove.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: notice.remove) }
                    return notice.content
                }
            }
        }
    }

    override func serviceExtensionTimeWillExpire() {
        hilltop_give_up()
        finish()
    }

    private func finish(_ prepare: (UNNotificationContent) -> UNNotificationContent = { $0 }) {
        let delivery = lock.withLock { defer { pending = nil }; return pending }
        if let (original, send) = delivery { send(prepare(original)) }
    }
}
