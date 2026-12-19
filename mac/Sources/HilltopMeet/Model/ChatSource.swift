import Foundation

/// Where chats come from. The app uses the bundled command. Tests and renders use `SampleSource`.
public protocol ChatSource: FileSource {
    func profile() async throws -> Profile
    /// Your name and your usual icon, in every chat and the ones to come. Where someone else has the icon, you keep yours.
    func setName(_ name: String) async throws
    func setUsualIcon(_ icon: String) async throws

    func chats() async throws -> [Chat]
    /// What shows in the chat, or one thread: the newest messages, or those before a position, oldest first.
    /// A thread's first message always comes along with its newest.
    func messages(_ chat: Chat.ID, thread: Message.ID?, before: Int64?, limit: Int) async throws -> [Message]
    /// The first message of each thread, those with something new for you first.
    func threads(in chat: Chat.ID) async throws -> [Message]
    /// A reply shows in its thread, and in the chat too if you say so.
    func send(_ text: String, to chat: Chat.ID, replyingTo: Message.ID?, alsoToChat: Bool, id: Message.ID?) async throws -> Message
    /// Up to a position, as messages are seen in the chat. Nil is everything, threads included, and takes an unread mark away too.
    func read(_ chat: Chat.ID, to position: Int64?) async throws -> Chat
    func read(thread: Message.ID, in chat: Chat.ID, to position: Int64) async throws -> Chat
    func markUnread(_ chat: Chat.ID) async throws -> Chat
    func pin(_ chat: Chat.ID, _ on: Bool) async throws -> Chat
    /// Pauses agents for everyone in the chat, or resumes them.
    func pause(_ chat: Chat.ID, _ on: Bool) async throws -> Chat

    func start(_ title: String, name: String, icon: String) async throws -> Chat
    func look(at link: String) async throws -> Invitation
    func join(_ link: String, name: String, icon: String) async throws -> Chat
    func setIcon(_ icon: String, in chat: Chat.ID, agent: String?) async throws -> Chat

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
    func agentPrompt(for chat: Chat.ID, onAnotherComputer: Bool) async throws -> String

    /// What changes, for as long as the stream is held. It ends if the connection to the command is lost.
    func events() -> AsyncStream<ChatEvent>
}

public extension ChatSource {
    func send(_ text: String, to chat: Chat.ID, replyingTo: Message.ID?, alsoToChat: Bool) async throws -> Message {
        try await send(text, to: chat, replyingTo: replyingTo, alsoToChat: alsoToChat, id: nil)
    }
}

public enum AttentionChange: Sendable, Equatable { case mode(String), snooze(until: Date), unsnooze }

public enum ChatEvent: Sendable, Equatable {
    /// Attached. Load what is on screen, then apply what follows.
    case ready
    case message(Message)
    case changed(Chat)
    /// Something you should be told about. Each comes once.
    case wake(Chat.ID, Wake)
    case connection(server: String, online: Bool)
    /// How much of a file on its way out has gone.
    case progress(FileProgress)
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
