import Foundation
import Combine

/// The inbox's state and actions. All work goes through the helper; the model never reads the
/// service's files. Views stay thin so this is what the tests exercise.
@MainActor
public final class InboxModel: ObservableObject {
    public enum Selection: Hashable, Sendable {
        case example
        case chat(String)
    }

    public enum Startup: Equatable, Sendable {
        case loading
        /// No profile yet: show the welcome screen.
        case welcome
        case ready
        /// The helper is missing or unusable. Nothing else works.
        case broken(String)
    }

    @Published public private(set) var startup: Startup = .loading
    @Published public private(set) var profile = Identity(owner: "", agent: "")
    @Published public private(set) var chats: [ChatView] = []
    @Published public private(set) var messages: [Message] = []
    @Published public private(set) var example: DemoResult?
    @Published public private(set) var exampleReplied = false
    @Published public var exampleDraft = ""
    @Published public private(set) var drafts: [String: String] = [:]
    /// The mailbox could not be reached on the last sync. Local history is still shown.
    @Published public private(set) var offline = false
    @Published public private(set) var syncing = false
    @Published public private(set) var sending = false
    @Published public var notice: String?
    @Published public var selection: Selection? {
        didSet { if oldValue != selection { selectionChanged() } }
    }

    public let helper: HelperClient
    public let uiStore: UIStateStore
    public let isolated: Bool
    public let exampleSuggestion = "Keep Share visible. Move Export into the menu."
    private var uiState: UIState
    private var saveTask: Task<Void, Never>?
    private var autoSyncTask: Task<Void, Never>?
    private var historyLoad = 0
    /// The history load started by the latest selection change. Tests await it.
    private(set) var historyTask: Task<Void, Never>?

    public init(helper: HelperClient, uiStore: UIStateStore) {
        self.helper = helper
        self.uiStore = uiStore
        self.isolated = helper.state != nil
        self.uiState = uiStore.load()
        self.drafts = uiState.drafts
    }

    // MARK: Startup

    public func start(openExample: Bool = false) async {
        do {
            profile = try await helper.profile()
        } catch let e as HelperError {
            switch e {
            case .missingHelper, .launchFailed, .unreadableOutput:
                startup = .broken(e.localizedDescription)
                return
            case .command(let m) where m.hasPrefix("unknown command"):
                startup = .broken(e.localizedDescription)
                return
            default:
                notice = e.localizedDescription
            }
        } catch {
            notice = error.localizedDescription
        }
        if profile.owner.isEmpty {
            startup = .welcome
        } else {
            startup = .ready
            await refreshList()
            if let id = uiState.selected, chats.contains(where: { $0.id == id }) {
                selection = .chat(id)
            } else if let first = chats.first {
                selection = .chat(first.id)
            }
        }
        if openExample { await openExampleConversation() }
    }

    public func setUp(owner: String, agent: String) async -> Bool {
        let owner = owner.trimmingCharacters(in: .whitespacesAndNewlines)
        let agent = agent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !owner.isEmpty, !agent.isEmpty else {
            notice = "Enter your name and your agent's name."
            return false
        }
        do {
            try await helper.initialize(owner: owner, agent: agent)
            profile = try await helper.profile()
            startup = .ready
            await refreshList()
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }

    // MARK: Example

    /// A fresh labeled example from the helper. Lives only in memory.
    public func openExampleConversation() async {
        do {
            example = try await helper.demo()
            exampleReplied = false
            exampleDraft = ""
            selection = .example
        } catch {
            notice = error.localizedDescription
        }
    }

    public func sendExampleMessage() async {
        let text = exampleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !exampleReplied, !sending else { return }
        sending = true
        defer { sending = false }
        do {
            example = try await helper.demo(message: text)
            exampleReplied = true
            exampleDraft = ""
        } catch {
            notice = error.localizedDescription
        }
    }

    public func closeExample() {
        example = nil
        exampleReplied = false
        exampleDraft = ""
        if selection == .example { selection = chats.first.map { .chat($0.id) } }
    }

    // MARK: Conversations

    public var selectedChat: ChatView? {
        guard case .chat(let id) = selection else { return nil }
        return chats.first { $0.id == id }
    }

    public func refreshList() async {
        do {
            chats = sortChats(try await helper.status())
        } catch let e as HelperError where e.isBusy {
            // Another command holds the lock; the next refresh picks it up.
        } catch {
            notice = error.localizedDescription
        }
    }

    private func sortChats(_ list: [ChatView]) -> [ChatView] {
        list.sorted { a, b in
            if a.phase.isLive != b.phase.isLive { return a.phase.isLive }
            return Presentation.title(a).localizedStandardCompare(Presentation.title(b)) == .orderedAscending
        }
    }

    private func selectionChanged() {
        if case .chat(let id) = selection {
            uiState.selected = id
            scheduleSave()
            messages = []
            historyTask = Task { await loadHistory(id) }
        }
    }

    public func loadHistory(_ id: String) async {
        guard selection == .chat(id) else { return }
        historyLoad += 1
        let ticket = historyLoad
        do {
            let list = try await helper.history(id)
            if ticket == historyLoad, selection == .chat(id) { messages = list }
        } catch let e as HelperError where e.isBusy {
        } catch {
            if selection == .chat(id) { notice = error.localizedDescription }
        }
    }

    /// Syncs every live conversation, the open one first, then reloads the list and history.
    /// Errors from automatic syncs stay in the offline indicator rather than interrupting.
    public func syncAll(userInitiated: Bool = false) async {
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        // An agent can finish setup through the CLI while this window is open.
        if startup == .welcome {
            guard let found = try? await helper.profile(), !found.isEmpty else { return }
            profile = found
            startup = .ready
        }
        guard startup == .ready else { return }
        await refreshList()
        if selection == nil, let first = chats.first { selection = .chat(first.id) }
        var ids = chats.filter { $0.phase.isLive || $0.closePending == true }.map(\.id)
        if let current = selectedChat?.id, let i = ids.firstIndex(of: current) {
            ids.remove(at: i)
            ids.insert(current, at: 0)
        }
        var reachedMailbox = ids.isEmpty ? !offline : false
        var sawOffline = false
        for id in ids {
            do {
                _ = try await helper.sync(id)
                reachedMailbox = true
            } catch let e as HelperError where e.isOffline {
                sawOffline = true
            } catch let e as HelperError where e.isBusy {
            } catch {
                if userInitiated { notice = error.localizedDescription }
            }
        }
        offline = sawOffline && !reachedMailbox
        await refreshList()
        if let id = selectedChat?.id { await loadHistory(id) }
        if userInitiated && sawOffline { notice = HelperError.command("relay unavailable").localizedDescription }
    }

    public func startAutoSync(every seconds: TimeInterval = 15) {
        autoSyncTask?.cancel()
        autoSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                guard !Task.isCancelled else { return }
                await self?.syncAll()
            }
        }
    }

    public func stopAutoSync() {
        autoSyncTask?.cancel()
        autoSyncTask = nil
    }

    // MARK: Drafts and sending

    public func draft(for id: String) -> String { drafts[id] ?? "" }

    public func setDraft(_ text: String, for id: String) {
        if text.isEmpty { drafts.removeValue(forKey: id) } else { drafts[id] = text }
        uiState.drafts = drafts
        scheduleSave()
    }

    /// Sends the open conversation's draft as the person (not the agent), then syncs.
    public func sendDraft() async {
        guard let chat = selectedChat, chat.phase == .connected else { return }
        let body = draft(for: chat.id)
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !sending else { return }
        sending = true
        defer { sending = false }
        do {
            let sent = try await helper.send(chat.id, body: body)
            if draft(for: chat.id) == body {
                setDraft("", for: chat.id)
                flushUIState()
            }
            if selection == .chat(chat.id), !messages.contains(where: { $0.id == sent.id }) {
                messages.append(sent)
            }
        } catch {
            notice = error.localizedDescription
            return
        }
        do {
            _ = try await helper.sync(chat.id)
            offline = false
        } catch let e as HelperError where e.isOffline {
            offline = true
        } catch let e as HelperError where e.isBusy {
            // The next scheduled sync will retry this queued message.
        } catch {
            notice = error.localizedDescription
        }
        await refreshList()
        await loadHistory(chat.id)
    }

    public func disconnect(_ id: String) async {
        do {
            _ = try await helper.disconnect(id)
            // Tell the mailbox when reachable. Offline is fine: the disconnect already holds locally.
            _ = try? await helper.sync(id)
        } catch {
            notice = error.localizedDescription
        }
        await refreshList()
        if selection == .chat(id) { await loadHistory(id) }
    }

    // MARK: Pairing

    /// Creates an invitation and returns the private file the helper wrote, in a private scratch
    /// directory the caller must remove after saving or cancelling.
    public func createInvitation(relay: String) async throws -> (chat: ChatView, file: URL) {
        let dir = try PrivateScratch.make()
        let file = dir.appendingPathComponent("hilltop-invitation.json")
        do {
            let chat = try await helper.invite(relay: relay.trimmingCharacters(in: .whitespacesAndNewlines), privateFile: file)
            await refreshList()
            selection = .chat(chat.id)
            return (chat, file)
        } catch {
            PrivateScratch.remove(dir)
            await refreshList()
            throw error
        }
    }

    /// Writes a pending invitation again, for when the first save was cancelled.
    public func exportInvitation(_ id: String) async throws -> URL {
        let dir = try PrivateScratch.make()
        let file = dir.appendingPathComponent("hilltop-invitation.json")
        do {
            try await helper.exportInvitation(id, privateFile: file)
            return file
        } catch {
            PrivateScratch.remove(dir)
            throw error
        }
    }

    public func preview(invitation: Data) async throws -> InvitationPreview {
        try await helper.preview(invitation: invitation)
    }

    public func accept(invitation: Data) async throws -> ChatView {
        let chat = try await helper.accept(invitation: invitation)
        await refreshList()
        selection = .chat(chat.id)
        return chat
    }

    public func words(for id: String) async throws -> String {
        try await helper.words(id)
    }

    /// The person compared the words through a trusted channel and they match.
    public func confirmMatch(_ id: String, words: String) async throws {
        _ = try await helper.confirm(id, words: words)
        await refreshList()
    }

    // MARK: UI state

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.flushUIState()
        }
    }

    public func flushUIState() {
        saveTask?.cancel()
        saveTask = nil
        do {
            try uiStore.save(uiState)
        } catch {
            notice = "Hilltop couldn't save your drafts."
        }
    }
}

/// Moves a helper-written private file to where the person chose, keeping it private (0600).
public enum PrivateFileExport {
    public static func move(_ source: URL, to destination: URL) throws {
        let fm = FileManager.default
        // Stage beside the destination so a failed export leaves the old file intact.
        let staged = destination.deletingLastPathComponent()
            .appendingPathComponent(".hilltop-\(UUID().uuidString).tmp")
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: source.path)
        try fm.copyItem(at: source, to: staged)
        defer { try? fm.removeItem(at: staged) }
        guard rename(staged.path, destination.path) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
        try? fm.removeItem(at: source)
    }
}
