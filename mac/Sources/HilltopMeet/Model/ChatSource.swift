import Foundation

/// Where chats come from. The app uses the bundled command. Tests and renders use `SampleSource`.
public protocol ChatSource: FileSource, GroupSource, AgentSource, InvitationSource {
    func profile() async throws -> Profile
    /// Your name and your usual icon, in every chat and the ones to come. Where someone else has the icon, you keep yours.
    func setName(_ name: String) async throws
    func setUsualIcon(_ icon: String) async throws
    func setUsualPicture(_ file: URL) async throws -> Profile

    func chats() async throws -> [Chat]
    /// What shows in the chat, or one thread: the newest messages, or those before a position, oldest first.
    /// A thread's first message always comes along with its newest.
    func messages(_ chat: Chat.ID, thread: Message.ID?, before: Int64?, limit: Int) async throws -> [Message]
    /// What follows a position, oldest first, and then what is still waiting to go. Fewer than `limit` are the last.
    func messages(_ chat: Chat.ID, thread: Message.ID?, after: Int64, limit: Int) async throws -> [Message]
    /// The first message of each thread, those with something new for you first.
    func threads(in chat: Chat.ID) async throws -> [Message]
    /// Messages that have every word, or words that begin with them, on this device only. The words are never sent anywhere.
    func search(_ words: String) async throws -> Found
    /// Messages in the chat and its threads with something shared, newest first: up to `limit` of each kind, or of one.
    func shared(in chat: Chat, _ kind: SharedKind?, before: Int64?, limit: Int) async throws -> SharedMessages
    /// A reply shows in its thread, and in the chat too if you say so.
    func send(_ text: String, to chat: Chat.ID, replyingTo: Message.ID?, alsoToChat: Bool, id: Message.ID?, preview: Bool) async throws -> Message
    /// What would go along with a message that says this: the first link in it that has something to show.
    func preview(_ text: String, typing: Bool) async throws -> LinkPreview?
    /// Sends what was written in a notification, and marks what it answers read. Asking again sends nothing twice.
    func answer(_ answer: Answer) async throws -> Message
    /// Puts an emoji on a message as you, or takes yours off. It gives back the whole message as it is then.
    func react(_ emoji: String, to message: Message.ID, in chat: Chat.ID, remove: Bool, picture: URL?) async throws -> Message
    /// Your whole answer to a question, in place of the one before. Nothing at all takes it back.
    func answer(question: Message.ID, in chat: Chat.ID, with response: Question.Response) async throws -> Message
    /// Ends a question that you or your agent asked, and says how.
    func close(question: Message.ID, in chat: Chat.ID, with response: Question.Response) async throws -> Message
    /// New words for a message of yours. It gives back the whole message, as a reaction does.
    func edit(_ text: String, message: Message.ID, in chat: Chat.ID) async throws -> Message
    /// Takes back a message of yours. It gives back what is left of it, which shows only where it has replies.
    func delete(_ message: Message.ID, in chat: Chat.ID) async throws -> Message
    /// Up to a position, as messages are seen in the chat. Nil is everything, threads included, and takes an unread mark away too.
    func read(_ chat: Chat.ID, to position: Int64?) async throws -> Chat
    func read(thread: Message.ID, in chat: Chat.ID, to position: Int64) async throws -> Chat
    func markUnread(_ chat: Chat.ID) async throws -> Chat
    func pin(_ chat: Chat.ID, _ on: Bool) async throws -> Chat
    /// Has agents wait for their name, for everyone in the chat, or not.
    func pause(_ chat: Chat.ID, _ on: Bool) async throws -> Chat

    func start(_ title: String, name: String, icon: String) async throws -> Chat
    func look(at link: String) async throws -> Invitation
    func join(_ link: String, name: String, icon: String) async throws -> Chat
    func setStatus(_ text: String, in first: Chat.ID) async throws -> Chat
    func setIcon(_ icon: String, in chat: Chat.ID, agent: String?) async throws -> Chat
    func setPicture(_ file: URL, in chat: Chat.ID, agent: String?) async throws -> Chat

    /// What notifies you in a chat, after a change if there is one.
    func attention(in chat: Chat.ID, _ change: AttentionChange?) async throws -> Attention

    func rename(_ chat: Chat.ID, to title: String) async throws -> Chat
    func leave(_ chat: Chat.ID) async throws -> Chat
    func forget(_ chat: Chat.ID) async throws
    func remove(seat: String, from chat: Chat.ID) async throws -> Chat
    func dismiss(agent: String, from chat: Chat.ID) async throws -> Chat

    func invite(to chat: Chat.ID, sharingEverything: Bool) async throws -> InviteLink
    func links(in chat: Chat.ID) async throws -> [InviteLink]
    func revoke(_ link: InviteLink.ID, in chat: Chat.ID) async throws
    func agentPrompt(for chat: Chat.ID) async throws -> String

    // Accounts, devices, QR pairing and optional email recovery.
    func account() async throws -> AccountView
    func createAccount(username: String, password: String, server: String, deviceName: String, deviceKind: String) async throws -> AccountView
    func signIn(username: String, password: String, server: String, deviceName: String, deviceKind: String) async throws -> SignInResult
    func signOut() async throws -> SignOutResult
    func devices() async throws -> DevicesList
    func removeDevice(id: String, password: String, newPassword: String?) async throws -> RemoveDeviceResult
    func changePassword(current: String, new: String) async throws
    func deleteAccount(password: String) async throws

    func startPairing() async throws -> PairingSession
    func pairingStatus(id: String) async throws -> PairingStatus
    func approvePairing(id: String, deviceName: String?) async throws -> ApprovePairingResult
    func joinPairing(url: String, deviceName: String, deviceKind: String, timeoutSeconds: Int) async throws -> SignInResult

    func emailStatus() async throws -> EmailStatus
    func addEmail(_ email: String) async throws
    func confirmEmail(_ email: String, code: String) async throws -> EmailStatus
    func removeEmail() async throws
    func startPasswordReset(identifier: String, server: String) async throws
    func finishPasswordReset(identifier: String, code: String, newPassword: String, server: String, deviceName: String, deviceKind: String) async throws -> SignInResult

    /// What changes, for as long as the stream is held. It ends if the connection to the command is lost.
    func events() -> AsyncStream<ChatEvent>
}

/// What sharing from another app needs besides. Only the command and the samples have it.
public protocol ShareSource: ChatSource {
    /// Those you write in most come first.
    func chatsByUse() async throws -> [Chat]
    /// Sends what waits, and gives back this message as it is then.
    func carryOn(_ message: Message) async throws -> Message
}

public extension ChatSource {
    func react(_ emoji: String, to message: Message.ID, in chat: Chat.ID, remove: Bool) async throws -> Message {
        try await react(emoji, to: message, in: chat, remove: remove, picture: nil)
    }

    func send(_ text: String, to chat: Chat.ID, replyingTo: Message.ID?, alsoToChat: Bool) async throws -> Message {
        try await send(text, to: chat, replyingTo: replyingTo, alsoToChat: alsoToChat, id: nil, preview: true)
    }
}

public enum AttentionChange: Sendable, Equatable { case mode(String), snooze(until: Date), unsnooze }

public enum ChatEvent: Sendable, Equatable {
    /// Attached. Load what is on screen, then apply what follows.
    case ready
    case message(Message)
    /// The reactions to a message changed, and this is all of it as it is now. It can be one that isn’t loaded.
    case reacted(Message)
    case changed(Chat)
    case group(ChatGroup)
    /// Someone asks you into a group by your username.
    case invitation(PersonalInvitation)
    /// Whether you are open to invitations changed, here or on another device.
    case account(AccountView)
    /// Something you should be told about. Each comes once.
    case wake(Chat.ID, Wake)
    case connection(server: String, online: Bool)
    /// How much of a file on its way out has gone.
    case progress(FileProgress)
    /// This device was removed from its account and its local chats were cleared.
    case deviceRemoved(server: String)
    /// The account vault changed and was reconciled locally.
    case vaultChanged(server: String, vaultVer: Int64)
    /// Another device asked to join via QR pairing.
    case pairing(server: String, pairingID: String)
    /// The account's active device list changed.
    case devicesChanged(server: String, devicesRev: Int64)
}

/// Something to tell a person, already in plain words.
public struct ChatProblem: Error, Equatable, LocalizedError, Sendable {
    public var code: String
    public var message: String
    public init(code: String, message: String) { self.code = code; self.message = message }
    public var errorDescription: String? { message }

    static func of(_ error: Error) -> ChatProblem {
        error as? ChatProblem ?? ChatProblem(code: "failed", message: error.localizedDescription)
    }
}
