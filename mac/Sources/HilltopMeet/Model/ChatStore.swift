import Foundation
import Observation

/// Everything the views read and change.
@MainActor @Observable
public final class ChatStore {
    public enum Phase: Equatable { case loading, ready, failed(String) }
    /// Adding someone to a chat, or to a whole group. `agents` is when it is only about those.
    public struct Adding: Equatable { public var place: String, agents = false }

    /// Opening a link, from the moment it arrives until you're in.
    public struct Joining: Equatable {
        public var link: String
        public var invitation: Invitation?
        public var icon = ""
        public var busy = false
        public var problem: String?
        /// Someone has joined with this link. It may have been you, on another device.
        public var used = false
    }

    public private(set) var phase = Phase.loading
    public private(set) var chats: [Chat] = [] { didSet { edits += 1; hideReplyingOnTime() } }
    /// In the order you came to be in them.
    public internal(set) var groups: [ChatGroup] = [] { didSet { edits += 1 } }
    /// An open chat you look inside without being in it. It goes when you go somewhere else.
    public internal(set) var looking: Chat? {
        didSet {
            // A preview has no change counter. Its list belongs to this visit only.
            if oldValue?.id != looking?.id {
                if let oldValue { forgetShared(oldValue.id) }
                if let looking { forgetShared(looking.id) }
            }
        }
    }
    /// The open chats of a group, as they were when you last asked.
    var openChats: [ChatGroup.ID: [OpenChat]] = [:]
    /// The group whose chats you're looking through.
    public var browsingIn: ChatGroup.ID? { didSet { if browsingIn == nil { uncovered(by: oldValue) } } }
    /// The group you're starting a chat in.
    public var startingIn: ChatGroup.ID? { didSet { if startingIn == nil { uncovered(by: oldValue) } } }
    /// A group's page over the list, on an iPhone.
    public var groupPage: ChatGroup.ID? { didSet { if groupPage == nil { uncovered(by: oldValue) } else { sharedPage = nil } } }
    /// Chat Info shows the page of the chat's group.
    public var showsGroup = false
    /// It leads back there, because that is where it was opened.
    @ObservationIgnored var fromChatInfo = false
    // These four are kept by chat, and by `place` for a thread.
    public internal(set) var messages: [String: [Message]] = [:]
    public private(set) var hasEarlier: [String: Bool] = [:]
    /// You went to a message far back, and what is loaded there stops before the newest. The rest comes as you scroll down.
    private(set) var hasLater: [String: Bool] = [:]
    /// Where the line above new messages goes, fixed when the chat or thread is opened.
    public private(set) var newFrom: [String: Int64] = [:]
    /// How often something was sent from here, in each chat and thread.
    private(set) var sends: [String: Int] = [:]
    /// Page Up and the like, pressed in a message box. They are for the conversation above it, by `place`.
    enum Turn { case up, down, start, end }
    struct Turned: Equatable { let way: Turn, count: Int }
    private(set) var turns: [String: Turned] = [:]
    /// The message you last went to, for its conversation to put on screen, and the part of it you were looking for.
    struct Landing: Equatable {
        let place: String, reading: Reading, spot: SoughtPart?, count: Int, at = ContinuousClock.now
        /// It is a question that waits for you. If the end shows it too, the chat is just at its end.
        var asked = false
    }
    private(set) var landing: Landing?
    func turn(_ way: Turn, in place: String) { turns[place] = Turned(way: way, count: (turns[place]?.count ?? 0) + 1) }
    /// The first messages of threads with something new for you, in chats you have looked at.
    var unreadThreads: [Chat.ID: [Message]] = [:]
    public private(set) var links: [Chat.ID: [InviteLink]] = [:]
    public private(set) var attention: [Chat.ID: Attention] = [:]
    /// Nil where there are no notifications, as in a build from source.
    public var permission: NoticePermission?
    /// Whether the Mac's Share menu has Hilltop in it. Nil where this copy can't be there.
    public var shareMenu: Bool?
    /// Your name and usual icon, as the command keeps them.
    public private(set) var profile = Profile(name: "", server: "")
    /// Your account and connected devices, once signed in.
    public internal(set) var account = AccountView(signedIn: false) { didSet { if account.signedIn { leftAccount = false } } }
    /// You signed out or deleted the account here yourself, or are about to.
    @ObservationIgnored var leftAccount = false
    public internal(set) var devicesList: [DeviceInfo] = []
    public internal(set) var devicesLoaded = false
    public internal(set) var emailStatus: EmailStatus?
    /// Sub-screen open from the welcome screen's "I Already Use Hilltop".
    public var arrivalMode: ArrivalMode?
    /// Presents the pairing/sign-in sheet when a pairing link arrives on a signed-out device with existing chats.
    public var pendingPairingSheet = false
    /// Shown calmly on the welcome screen after this device is removed from an account.
    public var removalNotice: String?
    /// Subtle note shown when another device joins the account.
    public internal(set) var deviceNotice: String?
    /// Woken immediately when a QR pairing request arrives on the stream.
    public internal(set) var incomingPairingID: String?
    public internal(set) var incomingPairingSeq: Int = 0
    public internal(set) var activePairing: PairingSession?
    public internal(set) var pairingStatus: PairingStatus?
    public internal(set) var pairingJoinInFlight = false
    public var accountProblem: String?
    public internal(set) var accountBusy = false
    /// Enabled only in real app launches so tests and proof renders never touch the keychain.
    public var savesPasswordsToKeychain = false
    @ObservationIgnored var pairingJoinTask: Task<Bool, Never>?
    @ObservationIgnored var pairingJoinGeneration = 0
    @ObservationIgnored var pendingPairingLink: String?
    public private(set) var offlineServers: Set<String> = []
    public var selection: Chat.ID? {
        didSet {
            guard selection != oldValue else { return }
            movie = nil; closeMarkUp()
            // The list leads to a chat, not back to a thread you had open in it.
            if restsOnList, let oldValue, keep.threads[oldValue] != nil { keep.threads[oldValue] = nil }
            opened(); looked()
        }
    }
    public var search = "" { didSet { if search.trimmingCharacters(in: .whitespacesAndNewlines) != oldValue.trimmingCharacters(in: .whitespacesAndNewlines) { lookFor(query) } } }
    /// What the search found in messages. Nil until the first answer.
    var found: Found?
    /// Why messages can't be searched.
    var searchProblem: String?
    /// The result the arrow keys are on.
    var picked: Pick?
    /// The search field should take the keyboard.
    var wantsSearch = false
    @ObservationIgnored var unfoldedToSearch = false
    @ObservationIgnored var finding: Task<Void, Never>?
    /// An iPhone shows one thing at a time. It rests on its list, a chat covers that, and a thread covers the chat. A Mac has them beside each other.
    public var restsOnList = false
    private var isCovered: Bool { restsOnList && thread != nil }
    var memberPage: MemberPage? { didSet { if memberPage == nil { uncovered(by: oldValue) } } }
    /// Something is over the chat, or in its place, so what comes in there hasn't been read.
    private var isAway: Bool { movie != nil || memberPage != nil || isMoving || joining != nil || starting || startingIn != nil || browsingIn != nil || groupPage != nil }
    private func uncovered(by page: Any?) { if page != nil { looked(); markRead(); markThreadRead() } }
    @ObservationIgnored private var isMoving = false
    /// Every way to a chat, or to a page over the chats, goes through here. All that covers them closes, then you go, and only what is in sight after both has been read.
    /// A new page that covers a chat belongs in `isAway` and here.
    func move(_ step: () -> Void = {}) {
        isMoving = true; pendingNotice = nil
        movie = nil; memberPage = nil; joining = nil; starting = false; startingIn = nil; browsingIn = nil; groupPage = nil; adding = nil
        step()
        isMoving = false
        looked(); markRead(); markThreadRead()
    }
    /// The page behind a link in each message box, by `place`.
    var previews: [String: LinkPreview] = [:]
    var playing: Playing?
    var movie: Movie? { didSet { if movie == nil { uncovered(by: oldValue) } } }
    /// Addresses another app shared. They go under the words.
    @ObservationIgnored var sharedLinks: [String] = []
    public var keep: Keepsake { didSet { if keep != oldValue { scheduleSave() } } }
    public var joining: Joining? { didSet { if joining == nil { uncovered(by: oldValue) } } }
    /// Moving through the list with the arrow keys, which keeps the keyboard there instead of in the message box.
    public var browsing = false
    /// Naming a new group.
    public var starting = false { didSet { if !starting, oldValue { uncovered(by: true) } } }
    public internal(set) var isStarting = false
    /// One panel at a time, so this closes a thread.
    public var showsInfo = false { didSet { if showsInfo { if !oldValue { sharedPage = nil; showsGroup = false }; if let id = selection, keep.threads[id] != nil { keep.threads[id] = nil }; refreshChatInfo() } } }
    /// On a phone Chat Info can also be reached inside Group Info.
    func refreshChatInfo() { refreshLinks(); refreshAttention(); refreshShared() }
    /// What was shared in each chat, once its Chat Info has been open.
    var shared: [Chat.ID: SharedList] = [:]
    @ObservationIgnored var readingShared: [Chat.ID: UUID] = [:]
    /// The page of it that Chat Info shows. Nil is Chat Info itself.
    public var sharedPage: SharedKind?
    public var adding: Adding?
    /// Those asking you to join, the latest first.
    public internal(set) var invitations: [PersonalInvitation] = [] { didSet { asks += 1 } }
    @ObservationIgnored var asks = 0
    /// The one you are joining, and what went wrong with one.
    var accepting: PersonalInvitation.ID?
    var invitationProblem: (id: PersonalInvitation.ID, why: String)?
    @ObservationIgnored var ignoring: Set<PersonalInvitation.ID> = []
    @ObservationIgnored var pendingInvitation: PersonalInvitation.ID?
    /// Your own agents, wherever they are.
    var agents: [MyAgent] = []
    /// An agent on its way into a chat because you named it.
    @ObservationIgnored var adds: Task<Void, Never>?
    /// The message of yours you're asked about before it is deleted.
    var deleting: Message?
    /// A chat whose box has formatting or a link in progress, even before the first word.
    var preparingDraft: Chat.ID?
    /// Where you're writing now, for the Format menu.
    public internal(set) var formatting: Writing?
    /// The last thing that went wrong, shown until the next action.
    public var problem: String? { didSet { problemThread = nil } }
    /// The thread it went wrong in, if it did.
    public internal(set) var problemThread: Message.ID?
    /// Goes up each time a thread is asked for, so that its message box takes the keyboard even if it was open already.
    public internal(set) var asked = 0
    /// The thread you chose to reply in. On an iPhone only that one opens with the keyboard up, since you may be there to read.
    @ObservationIgnored var replying: Message.ID?
    /// The window is in front, so what is on screen is being read.
    public var isWatching = false { didSet { if isWatching { markRead(); markThreadRead(); looked() } } }
    /// The message an emoji is being chosen for.
    var choosing: Choosing?
    var makingReaction: ReactionDraft?
    /// Long blocks of code someone asked to see all of. They stay that way until Hilltop closes.
    var unfolded: Set<String> = []
    /// The latest reaction on its way to the command.
    @ObservationIgnored var reacting: Task<Void, Never>?
    /// The message you just reacted to, until there is news of it.
    @ObservationIgnored var reactingTo: Message.ID?
    /// Your answers to questions that the command hasn't taken yet.
    @ObservationIgnored var saying: [Message.ID: Saying] = [:]
    /// Answers from notifications on their way to the command.
    @ObservationIgnored var answering: Set<Answer.ID> = []
    /// The message box files are being chosen for, by its `place`.
    var attaching: String?
    /// The message box that last had the keyboard.
    @ObservationIgnored var writing: String?
    /// A picture seen up close, over everything else.
    public var viewing: Viewing? { didSet { if viewing == nil { looked() } } }
    /// A picture being drawn on, over that.
    public internal(set) var marking: MarkingUp? { didSet { if marking == nil { looked() } } }
    /// Where writing goes on in a message box whose list has just changed, by place.
    @ObservationIgnored var goesOn: [String: Int] = [:]
    public let files: FileShelf
    /// Fixed in renders so that they repeat.
    public var now: () -> Date = Date.init

    /// Shows notifications. Nil in tests and renders.
    @ObservationIgnored public var notifier: (any Notifying)?
    /// The notification you pressed, until the chat it is about is here. Going anywhere else ends that.
    @ObservationIgnored private var pendingNotice: (chat: Chat.ID, thread: Message.ID?)?
    @ObservationIgnored public weak var updater: (any Updating)?
    public var update = AppUpdate.off
    #if os(macOS)
    public enum SettingsTab { case general, notifications, devices, updates }
    public var settingsTab = SettingsTab.general
    #endif

    let source: ChatSource
    private let file: URL?
    /// Holds copies of files waiting to be sent.
    let room: URL
    private var listening: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    private var reloading: Set<Chat.ID> = []
    private var reloadAgain: Set<Chat.ID> = []
    /// The conversations that are scrolled up, by `place`. Only the view knows: when you come straight back, it can be the one you left, where you left it.
    @ObservationIgnored private var scrolledUp: Set<String> = []
    /// A message you were reading further up, and where on the screen it was. On an iPhone that is a point from 0 at the top to 1 at the bottom,
    /// because the screen turns. On the Mac it is how far down the message starts.
    struct Reading: Equatable {
        let message: Message.ID, at: CGFloat
        /// How tall the message was there, in how wide a window and with what size of text. Only the Mac needs them, to find the same line again.
        var height: CGFloat = 0, width: CGFloat = 0, text: CGFloat = 0
    }
    /// Where you were reading, by `place`. A chat you come back to goes on from here, and so does an iPad whose window gets another layout. Nothing for one that was at its end.
    @ObservationIgnored var readingAt: [String: Reading] = [:]
    var atBottom: Bool { selection.map { !scrolledUp.contains($0) } ?? true }
    var threadAtBottom: Bool { openPlace.map { !scrolledUp.contains($0) } ?? true }
    /// A thread on its way to the screen. Nothing in it has been read yet.
    @ObservationIgnored private var entering: String?
    /// Whose message you pressed Reply on to enter it.
    @ObservationIgnored private var enteringFor: Author?
    /// How far each thread has been marked read from here.
    @ObservationIgnored private var threadRead: [String: Int64] = [:]
    /// Chats this device has kept nothing of.
    @ObservationIgnored private var forgotten: Set<Chat.ID> = []
    /// Counts changes to `chats`, to notice one made while waiting for the list.
    @ObservationIgnored var edits = 0
    private var iconsAsked: Set<String> = []
    // Only live arrivals get a timestamp. Keep it across the handoff from
    // a local placeholder to the command's answer, never across chat switches.
    @ObservationIgnored private(set) var arrival: Arrival?
    /// A message that has just come, and from where.
    struct Arrival: Equatable {
        enum From: Equatable {
            case someone
            /// The three dots that said it was coming.
            case dots
            /// The message box of this place, where you wrote it.
            case box(String)
        }
        let id: Message.ID, at: ContinuousClock.Instant
        var from = From.someone
    }
    @ObservationIgnored var thrown: Thrown?
    /// Where the last line of what you write ends in each message box, in the window. Your words set off from there.
    @ObservationIgnored var writtenAt: [String: CGPoint] = [:]
    /// The same for the icon and the three dots of a reply on its way.
    @ObservationIgnored var dotsAt: [String: DotsPlace] = [:]
    @ObservationIgnored private var lastDelivery: ContinuousClock.Instant?
    nonisolated static let page = 100

    public init(source: ChatSource, file: URL? = nil) {
        self.source = source; self.file = file; files = FileShelf(source: source)
        room = (file?.deletingLastPathComponent() ?? FileManager.default.temporaryDirectory.appendingPathComponent("Hilltop-" + UUID().uuidString)).appendingPathComponent("waiting")
        keep = Keepsake.load(file)
        for (chat, list) in keep.files { keep.files[chat] = list.filter { FileManager.default.fileExists(atPath: place($0).path) } }
        // Quitting may have come between a mark and the picture that shows it.
        for (place, list) in keep.files { for i in list.indices { keep.files[place]?[i].marks?.drawn = false }; drawMarks(in: place) }
        files.tidying = FileShelf.tidy(room, keeping: Set(keep.files.values.joined().map(\.id)))
    }

    public var selected: Chat? { chat(selection) }
    public var unreadTotal: Int { chats.filter(\.isActive).reduce(0) { $0 + max($1.unread, $1.markedUnread == true ? 1 : 0) } }
    public var isOffline: Bool { !offlineServers.isEmpty }
    var visibleChats: [Chat] {
        let q = query
        if q.isEmpty || keep.sidebarCollapsed { return lines.compactMap(\.chat) }
        return chats.filter { matches($0, q) != nil }
    }
    /// A single-device newcomer can also reach their existing account from the welcome screen.
    public var isNew: Bool { phase == .ready && chats.isEmpty }

    // MARK: Loading and listening

    public func run() async {
        wanted = true; cameBack = now()
        // You've seen what was below the line from last time.
        for place in [selection, openPlace].compactMap({ $0 }) { newFrom[place] = nil }
        await load()
        // You can leave the app while the list is on its way.
        guard wanted else { return }
        listening?.cancel()
        listening = Task { [weak self, source] in
            var pause = 1.0
            while !Task.isCancelled {
                for await event in source.events() {
                    pause = 1
                    guard let self, !Task.isCancelled else { return }
                    await self.apply(event)
                }
                try? await Task.sleep(for: .seconds(pause))
                pause = min(pause * 2, 30)
            }
        }
    }

    /// You're back, and it kept listening because something of yours was still going out. What was said in the meantime you missed all the same.
    /// Call this before you can see it, because seeing it reads it.
    public func returned() {
        cameBack = now()
        for place in [selection, openPlace].compactMap({ $0 }) { newFrom[place] = nil }
        markMissed(); markMissedReplies()
    }

    /// When listening was last asked for. What was said before then was missed.
    @ObservationIgnored private var cameBack = Date.distantPast
    /// Listening was asked for and not called off since.
    @ObservationIgnored private var wanted = false
    public func stop() { wanted = false; listening?.cancel(); listening = nil; settleMarkUp(); saveNow() }

    public func load() async {
        do {
            meet(try await source.profile())
            // You can start or join while the list is on its way. An answer from before that would lose the new chat.
            var before: Int, list: [Chat], heads: [ChatGroup]
            repeat { before = edits; list = try await source.chats(); heads = (try? await source.groups()) ?? groups } while edits != before
            take(heads, list)
            for chat in chats where !chat.isUnread { notifier?.clear(chat.id) }
            if let acc = try? await source.account() {
                account = acc
                if acc.signedIn {
                    Task { [weak self] in
                        await self?.refreshInvitations()
                        await self?.refreshDevices()
                        await self?.refreshEmailStatus()
                    }
                } else {
                    devicesList = []
                    devicesLoaded = false
                    emailStatus = nil
                }
            }
            phase = .ready
            Task { await refreshAgents() }
            openPending()
            if let id = pendingInvitation { pendingInvitation = nil; Task { await accept(id) } }
            if selected == nil { selection = chats.contains { $0.id == keep.selection } ? keep.selection : restsOnList ? nil : chats.first?.id }
            giveIcons()
            sendAnswers()
            await moveOldReplies()
            if let id = selection { await reload(id) }
            if let place = openPlace { await reload(place) }
            if let queued = pendingPairingLink {
                pendingPairingLink = nil
                await openPairingLink(queued)
            }
        } catch { if phase != .ready { phase = .failed(ChatProblem.of(error).message) } }
    }

    func apply(_ event: ChatEvent) async {
        switch event {
        case .ready: await load()
        case .message(let m):
            insert(m); settle(m); answeredInThread(m)
        case .reacted(let m):
            if m.id == reactingTo { reactingTo = nil }
            replace(m); settle(question: m)
        case .group(let group):
            update(group)
        case .changed(let chat):
            // It goes under its heading in one step.
            if let id = chat.group, group(id) == nil { await refreshGroups() }
            update(chat)
            if !chat.isActive { sendAnswers(to: chat.id) }
            if chat.id == selection {
                await reload(chat.id)
                if let place = openPlace { await reload(place) }
            } else { drop(chat.id) }
        case .invitation(let invitation): arrived(invitation)
        case .account(let now): account = now
        case .wake(let id, let wake):
            guard shouldNotify(id) else { return }
            var wake = wake
            // “General” alone could be any of them.
            if let chat = chat(id) { wake.title = [chat.title, chat.isDirect ? nil : groupTitle(beside: chat)].compactMap { $0 }.joined(separator: ", ") }
            if let notice = Notice(id, wake) { notifier?.show(notice) }
        case .connection(let server, let online):
            if online { offlineServers.remove(server); files.tryAgain() } else { offlineServers.insert(server) }
            // What is said in a chat you look inside comes from the server alone.
            if online, let id = looking?.id, messages[id] == nil { problem = nil; await reload(id) }
        case .progress(let progress): files.sent(progress)
        // The server says so too when you sign out yourself.
        case .deviceRemoved where leftAccount: break
        case .deviceRemoved:
            clearLocalAccountState(notice: "This device was removed from your account, and its chats were cleared.")
        case .vaultChanged:
            await load()
        case .pairing(_, let pairingID):
            incomingPairingID = pairingID
            incomingPairingSeq += 1
            if activePairing?.id == pairingID {
                await pollPairingStatus(id: pairingID)
            }
        case .devicesChanged:
            await handleDevicesChanged()
        }
    }

    func clearLocalAccountState(notice: String?) {
        let oldChatIDs = chats.map(\.id)
        for id in oldChatIDs { notifier?.clear(id) }
        cancelPairingJoin()
        files.reset()
        files.tidying = FileShelf.tidy(room, keeping: [])
        search = ""
        offlineServers = []
        forgetInvitations(); ignoring = []; accepting = nil
        chats = []; groups = []; looking = nil; openChats = [:]
        memberPage = nil; browsingIn = nil; startingIn = nil; groupPage = nil; showsGroup = false
        messages = [:]
        hasEarlier = [:]; hasLater = [:]; landing = nil
        newFrom = [:]
        sends = [:]; readingAt = [:]
        unreadThreads = [:]
        links = [:]
        attention = [:]
        shared = [:]; readingShared = [:]
        selection = nil
        showsInfo = false
        adding = nil
        joining = nil
        starting = false
        viewing = nil
        marking = nil
        choosing = nil
        problem = nil
        accountProblem = nil
        account = AccountView(signedIn: false)
        leftAccount = notice == nil
        devicesList = []
        devicesLoaded = false
        emailStatus = nil
        activePairing = nil
        pairingStatus = nil
        incomingPairingID = nil
        deviceNotice = nil
        arrivalMode = nil
        pendingPairingSheet = false
        pendingPairingLink = nil
        removalNotice = notice
        profile = Profile(name: "", server: profile.server)
        keep.selection = nil
        keep.drafts = [:]; keep.named = [:]; keep.edits = [:]; keep.unsaved = [:]; keep.answering = [:]
        keep.answers = []
        keep.files = [:]; keep.noPreview = [:]; previews = [:]; playing = nil
        keep.threads = [:]
        keep.alsoToChat = []
        keep.statusDrafts = [:]; keep.nameDrafts = [:]
        keep.name = ""
        keep.myName = nil
        keep.newGroup = NewGroup(); keep.newChats = [:]; keep.folded = []; keep.lastGroup = nil
        phase = .ready
        saveNow()
    }

    /// Pinned chats hold their places at the top. The rest go by what happened last.
    private func sorted(_ list: [Chat]) -> [Chat] {
        list.filter(\.isPinned).sorted { ($0.pinnedAt ?? 0, $0.id) < ($1.pinnedAt ?? 0, $1.id) }
            + list.filter { !$0.isPinned }.sorted { ($0.lastAt ?? 0, $0.id) > ($1.lastAt ?? 0, $1.id) }
    }

    /// All of both, as the command has them.
    func take(_ groups: [ChatGroup], _ list: [Chat]) {
        self.groups = groups; chats = sorted(list)
        if let id = looking?.id, chats.contains(where: { $0.id == id }) { looking = nil }
        for group in groups where !group.isActive { leaveOff(in: group) }
        openPending()
    }

    /// An answer and an event can pass each other. The older one would bring back a chat you just left.
    private func isOlder(_ chat: Chat) -> Bool {
        guard let shown = chats.first(where: { $0.id == chat.id })?.changed, let changed = chat.changed else { return false }
        return changed < shown
    }

    /// Takes your name and icon from the command, which may have changed them while the app was closed or beside it.
    private func meet(_ fresh: Profile) {
        // A name being typed to join or start with stays as it is.
        let first = phase != .ready, changed = fresh.name != profile.name && joining == nil
        if !fresh.name.isEmpty, first || changed || keep.name.isEmpty { keep.name = fresh.name }
        profile = fresh
    }
    func refreshProfile() async { if let fresh = try? await source.profile() { meet(fresh) } }

    func update(_ chat: Chat) {
        // That one is over can come after it was forgotten here, and then there is nothing to end.
        if isOlder(chat) || !chat.isActive && forgotten.contains(chat.id) && !chats.contains(where: { $0.id == chat.id }) { return }
        if !chat.isUnread { notifier?.clear(chat.id) }
        // Your own name or icon changed, perhaps from a command line.
        if let me = chat.me, let was = chats.first(where: { $0.id == chat.id })?.me, (me.name, me.icon, me.picture) != (was.name, was.icon, was.picture) { Task { await refreshProfile() } }
        if looking?.id == chat.id { looking = nil }
        chats = sorted(chats.filter { $0.id != chat.id } + [chat])
        // The first chat can come from a command line while the window is still greeting you.
        if selection == nil, !restsOnList { selection = chat.id }
        giveIcons()
        if chat.id == selection, showsInfo || groupPage != nil && group(of: chat)?.id == groupPage { refreshChatInfo() }
        if chat.id == selection { markMissed(); markRead() }
        openPending()
    }

    /// What was said while nobody was listening starts below a line, also in the chat that was open all along.
    /// It can come with the list or one by one after you're back, so what counts is when it was said.
    /// The first one puts the line there, and it stays while the rest arrive and are read.
    private func markMissed() {
        if let chat = selected, chat.isActive, chat.unread > 0, let me = chat.me { markMissed(in: chat.id, after: me.readTo) }
    }
    /// The same for the open thread, which has been read up to a place of its own. Its first message says how far, so this is for when that was just fetched.
    private func markMissedReplies() {
        if let place = openPlace, selected?.isActive == true, let replies = messages[place]?.first?.replies, replies.isUnread, let read = replies.readTo { markMissed(in: place, after: read) }
    }
    private func markMissed(in place: String, after read: Int64) {
        guard newFrom[place] == nil, hasLater[place] != true, let first = firstNew(in: place, after: read), first.date < cameBack else { return }
        newFrom[place] = read; setLine(in: place)
    }
    private func firstNew(in place: String, after read: Int64) -> Message? {
        messages[place]?.first { ($0.pos ?? 0) > read && $0.isTalk && $0.from?.isMe != true }
    }
    /// What is unread in a chat may all be in its threads. Then the chat has no line, or the next thing said would get one.
    /// What you said yourself isn't new either, as when you answered from a notification, so the line goes below it.
    private func setLine(in place: String) {
        guard let from = newFrom[place], let said = messages[place], hasLater[place] != true else { return }
        guard let first = firstNew(in: place, after: from)?.pos else { newFrom[place] = nil; return }
        if let mine = said.last(where: { $0.isTalk && $0.pos.map { $0 > from && $0 < first } == true })?.pos { newFrom[place] = mine }
    }

    /// Waits for the first sign to run out. It looks again then, because the clock may have been changed or a later sign may hold.
    @ObservationIgnored private var hiding: Task<Void, Never>?
    private func hideReplyingOnTime() {
        hiding?.cancel(); hiding = nil
        guard let next = chats.lazy.flatMap(\.members).compactMap(\.replying).joined().map(\.until).min() else { return }
        let left = max(0, next - now().milliseconds)
        hiding = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(left)) } catch { return }
            guard let self else { return }
            let now = now()
            chats = chats.map { $0.dropping { $1.isOver(at: now) } ?? $0 }
        }
    }
    /// A message takes the place of the sign that it was coming, in one step. The command says the same a moment later.
    private func answered(by m: Message) -> Bool {
        guard let i = chats.firstIndex(where: { $0.id == m.chat }), let after = chats[i].dropping({ $0.id == m.from?.id && $1.isAnswered(by: m) }) else { return false }
        chats[i] = after
        return true
    }

    private func received(_ m: Message, in place: String) {
        guard selection == m.chat, place == m.chat ? atBottom : place == openPlace && threadAtBottom, !isAway else { return }
        let time = ContinuousClock.now
        defer { lastDelivery = time }
        // Don't replay a burst of messages while catching up.
        if let lastDelivery, lastDelivery.duration(to: time) < .milliseconds(200) { return }
        arrival = Arrival(id: m.id, at: time)
    }

    func remove(_ m: Message) {
        for place in messages.keys where Self.parts(place).chat == m.chat { messages[place]?.removeAll { $0.id == m.id } }
    }
    /// What the command answered. The listener can be faster, and then the news that a message has gone is already here.
    func insert(answer m: Message) {
        if m.pos == nil, messages.values.contains(where: { $0.contains { $0.id == m.id && $0.pos != nil } }) { return }
        insert(m)
    }

    func insert(_ m: Message) {
        files.arrived(m)
        let expected = m.isTalk && !messages.values.contains(where: { $0.contains { $0.id == m.id } }) && answered(by: m)
        if m.showsInChat { insert(m, in: m.chat) }
        if m.isTalk { insert(m, in: Self.place(m.chat, m.threadID)) }
        // The icon and name are on screen already, so they don’t fade in once more.
        if expected, arrival?.id == m.id { arrival?.from = .dots }
    }
    private func insert(_ m: Message, in place: String) {
        // What isn't loaded is read whole when it is opened.
        guard var list = messages[place] else { return }
        var carriedPlaceholder: Message?
        if let i = list.firstIndex(where: { $0.id == m.id }) {
            let existing = list[i]
            if existing.isPlaceholder { carriedPlaceholder = existing }
            let replies = m.replies ?? existing.replies // an event leaves them out
            list[i] = m; list[i].replies = replies
        } else {
            // It comes with the rest, once you get there.
            if hasLater[place] == true { return }
            received(m, in: place)
            // Streamed entries normally arrive in order. Only sort if a
            // pending message or an older entry could change that order.
            if let pos = m.pos, let last = list.last?.pos, pos > last {
                messages[place]?.append(m)
                return
            }
            list.append(m)
        }
        messages[place] = Self.ordered(list)
        if let old = carriedPlaceholder, !m.isPlaceholder {
            // A reply also sent to the chat has a placeholder in each place.
            let last = !messages.values.contains { $0.contains { $0.id == old.id && $0.isPlaceholder } }
            files.carry(old, to: m, last: last)
        }
    }

    /// Takes the whole message as it is now, wherever it shows. One that isn’t loaded is read when it is.
    func replace(_ m: Message) { show(withSaying(m)) }
    func show(_ m: Message) {
        for place in messages.keys where Self.parts(place).chat == m.chat {
            // One still on its way to the command brings its files along when it arrives.
            if let i = messages[place]?.firstIndex(where: { $0.id == m.id && !$0.isPlaceholder }) { if m.isGone { messages[place]?.remove(at: i) } else { messages[place]?[i] = m } }
        }
        tidy(after: m); tidy(question: m)
    }

    /// Forgets what was loaded of a chat, to read it whole when it is opened again.
    private func drop(_ id: Chat.ID) {
        for place in messages.keys where Self.parts(place).chat == id { messages[place] = nil; hasLater[place] = nil }
        unreadThreads[id] = nil
    }

    /// In the chat's order, then what is still waiting to go.
    static func ordered(_ list: [Message]) -> [Message] {
        list.enumerated().sorted { a, b in
            let x = a.element.pos ?? .max, y = b.element.pos ?? .max
            return x == y ? (a.element.at, a.offset) < (b.element.at, b.offset) : x < y
        }.map(\.element)
    }

    /// An open chat you're not in isn't on this device.
    private func said(_ id: Chat.ID, _ thread: Message.ID?, before: Int64? = nil, after: Int64? = nil, _ limit: Int) async throws -> [Message] {
        let found: [Message]
        if looking?.id == id { found = try await source.inside(id, thread: thread, before: before, after: after, limit: limit) }
        else if let after { found = try await source.messages(id, thread: thread, after: after, limit: limit) }
        else { found = try await source.messages(id, thread: thread, before: before, limit: limit) }
        return saying.isEmpty ? found : found.map(withSaying)
    }

    /// Fetches what is on screen. Overlapping requests for one chat or thread become one more afterwards.
    func reload(_ place: String) async {
        guard !reloading.contains(place) else { reloadAgain.insert(place); return }
        reloading.insert(place)
        let (id, thread) = Self.parts(place)
        repeat {
            reloadAgain.remove(place)
            do {
                if hasLater[place] == true { try await reloadPart(place); continue }
                let fresh = try await said(id, thread, before: nil, Self.page)
                // A thread's first message leads, however many replies there are between it and the newest.
                let lead = thread == nil ? [] : Array(fresh.prefix(1)), page = fresh.dropFirst(lead.count), first = page.compactMap(\.pos).min() ?? 0
                let since = fresh.count >= Self.page && !returning.contains(place) ? try await sinceReading(place, page, first) : nil
                let now = (messages[place] ?? []).filter { $0.id != lead.first?.id }
                // Earlier pages stay, as long as the newest one begins among them. Something of yours can be further on already, with a gap before it.
                let meets = now.contains { $0.id == page.first?.id }
                let earlier = since?.messages ?? (fresh.count >= Self.page && meets ? now.filter { ($0.pos ?? .max) < first } : [])
                // Words on their way out stay until the command returns them.
                let freshIDs = Set(lead.map(\.id) + page.map(\.id))
                messages[place] = lead + earlier + page + now.filter { $0.isPlaceholder && !freshIDs.contains($0.id) }
                if !keep.answering.isEmpty { messages[place]?.forEach(tidy(question:)) }
                if let since { hasEarlier[place] = since.more } else if earlier.isEmpty { hasEarlier[place] = fresh.count >= Self.page }
                if thread != nil { told[place] = fresh.compactMap(\.pos).max() }
                for old in now where old.isPlaceholder && freshIDs.contains(old.id) {
                    if let real = messages[place]?.first(where: { $0.id == old.id }) {
                        let last = !messages.values.contains { $0.contains { $0.id == old.id && $0.isPlaceholder } }
                        files.carry(old, to: real, last: last)
                    }
                }
                if entering == place, let replies = lead.first?.replies {
                    newFrom[place] = replies.isUnread ? replies.readTo : nil; setLine(in: place)
                }
            } catch {
                if looking?.id == id, messages[place] == nil { problem = whyNotInside(error) }
                // A thread that is no longer here, as after being let back in.
                if thread != nil, keep.threads[id] == thread, ChatProblem.of(error).code == "no_message" { if id == selection { closeThread() } else { keep.threads[id] = nil } }
            }
        } while reloadAgain.contains(place)
        reloading.remove(place); returning.remove(place)
        if entering == place { entering = nil; putName(in: place, answering: enteringFor) }
        if place == selection { setLine(in: place); markMissed(); markRead() } else if place == openPlace { markMissedReplies(); markThreadRead() }
        if thread == nil { await refreshThreads(id) }
    }

    /// More may have been said than fits in a page since you were reading here. This is all of it from where you were, or that place would be gone.
    /// Nil when it is in the newest page, or in what is here and meets that. A place too far back is let go of.
    private func sinceReading(_ place: String, _ page: ArraySlice<Message>, _ first: Int64) async throws -> (messages: [Message], more: Bool)? {
        let (id, thread) = Self.parts(place), here = messages[place] ?? []
        guard let reading = readingAt[place]?.message, reading != thread, !page.contains(where: { $0.id == reading }),
              !here.contains(where: { $0.id == reading }) || !here.contains(where: { $0.id == page.first?.id }) else { return nil }
        var found: [Message] = [], more = true
        for _ in 0..<5 where more {
            let next = try await said(id, thread, before: found.first?.pos ?? first, Self.page)
            more = next.count >= Self.page
            found = next.filter { $0.id != thread } + found
            if found.contains(where: { $0.id == reading }) { return (found, more) }
        }
        if readingAt[place]?.message == reading { readingAt[place] = nil }
        return nil
    }

    func loadEarlier(_ place: String, _ limit: Int = page) async {
        let (id, thread) = Self.parts(place), lead = thread == nil ? 0 : 1
        guard let first = messages[place]?.dropFirst(lead).first(where: { $0.pos != nil })?.pos,
              let page = try? await said(id, thread, before: first, limit),
              !Task.isCancelled, id == selection, let now = messages[place],
              // You may have gone to another part of the chat meanwhile.
              now.dropFirst(lead).first(where: { $0.pos != nil })?.pos == first else { return }
        let known = Set(now.map(\.id))
        messages[place] = now.prefix(lead) + page.filter { !known.contains($0.id) } + now.dropFirst(lead)
        hasEarlier[place] = page.count == limit
    }

    // MARK: Far back

    /// On from the last message that is loaded. The last page meets the newest message, and then the chat is as it always is.
    func loadLater(_ place: String, _ limit: Int = page) async {
        let (id, thread) = Self.parts(place)
        guard hasLater[place] == true, let last = messages[place]?.compactMap(\.pos).last,
              let page = try? await said(id, thread, after: last, limit),
              !Task.isCancelled, id == selection, hasLater[place] == true, let now = messages[place], now.compactMap(\.pos).last == last else { return }
        let known = Set(now.map(\.id))
        messages[place] = now + page.filter { !known.contains($0.id) }
        // Something may have been said since that page was read.
        if page.count < limit { hasLater[place] = nil; await reload(place) }
    }
    /// The same messages as they are now.
    private func reloadPart(_ place: String) async throws {
        let (id, thread) = Self.parts(place), lead = thread == nil ? 0 : 1
        guard let list = messages[place], let first = list.dropFirst(lead).compactMap(\.pos).first else { hasLater[place] = nil; reloadAgain.insert(place); return }
        let fresh = try await said(id, thread, after: first - 1, min(list.count - lead, 1000)), end = fresh.compactMap(\.pos).last ?? 0
        guard messages[place] == list else { reloadAgain.insert(place); return }
        messages[place] = list.prefix(lead) + fresh.filter { $0.id != thread } + list.dropFirst(lead).filter { $0.pos ?? .max > end }
    }
    /// On their way back to the newest message, from however far.
    @ObservationIgnored private var returning: Set<String> = []
    func toNewest(_ place: String) async {
        guard hasLater[place] == true else { return }
        hasLater[place] = nil; readingAt[place] = nil; returning.insert(place)
        await reload(place)
    }
    /// So that a chat or thread opens at its newest message.
    private func forgetPart(_ place: String) { if hasLater[place] == true { hasLater[place] = nil; messages[place] = nil; readingAt[place] = nil } }

    /// Some of a conversation, and whether there is more on either side.
    private struct Part { var messages: [Message], earlier: Bool, later: Bool }
    @ObservationIgnored private var going: Task<Void, Never>?
    /// The chat that opens in a moment.
    @ObservationIgnored private var goingTo: Chat.ID?
    /// Opens the chat at a message, or the thread it is in. One that isn't loaded comes with what was said around it, and only then does the chat open.
    func go(to m: any Destination, asked: Bool = false, browsing: Bool = false, spot: @escaping @MainActor (Message) -> SoughtPart? = { _ in nil }) {
        guard chat(m.chat) != nil else { return }
        going?.cancel()
        goingTo = m.chat
        let thread = m.showsInChat ? nil : m.thread, place = Self.place(m.chat, thread)
        if let here = messages[place], here.contains(where: { $0.id == m.id }) {
            return land(on: m, asked, browsing, spot, in: thread, Part(messages: here, earlier: hasEarlier[place] == true, later: hasLater[place] == true))
        }
        going = Task {
            let part = try? await around(m, in: thread)
            if !Task.isCancelled { land(on: m, asked, browsing, spot, in: thread, part) }
        }
    }
    private func around(_ m: any Destination, in thread: Message.ID?) async throws -> Part {
        let half = Self.page / 2
        // Still waiting to go, so it is at the end.
        guard let pos = m.pos else { let all = try await said(m.chat, thread, before: nil, Self.page); return Part(messages: all, earlier: all.count >= Self.page, later: false) }
        async let first = thread == nil ? [] : said(m.chat, thread, before: nil, 1)
        async let before = said(m.chat, thread, before: pos + 1, half)
        async let after = said(m.chat, thread, after: pos, half)
        let (lead, up, down) = try await (first, before, after)
        return Part(messages: lead + (up + down).filter { $0.id != lead.first?.id }, earlier: up.count >= half, later: down.count >= half)
    }
    private func land(on m: any Destination, _ asked: Bool, _ browsing: Bool, _ spot: (Message) -> SoughtPart?, in thread: Message.ID?, _ part: Part?) {
        let place = Self.place(m.chat, thread), it = part?.messages.first { $0.id == m.id }
        // A Mac has the list of what was shared beside the chat, for the next one. An iPhone's list covers it.
        if restsOnList || thread != nil || !asked && (sharedPage == nil || m.chat != selection) { showsInfo = false }
        adding = nil; viewing = nil
        // Said before it opens, or it would count as read to the end.
        if it != nil { scrolledUp.insert(place) }
        show(m.chat, browsing: browsing)
        // From the list, a chat comes with the thread you had open beside it.
        if let thread { openThread(thread); self.browsing = browsing } else if !asked || restsOnList { closeThread() }
        guard let it, let part else { return }
        let spot = spot(it)
        if let code = spot?.folded { unfolded.insert(code) }
        messages[place] = part.messages; hasEarlier[place] = part.earlier; hasLater[place] = part.later ? true : nil
        #if os(macOS)
        let reading = Reading(message: m.id, at: 120)
        #else
        let reading = Reading(message: m.id, at: 0.2)
        #endif
        readingAt[place] = reading
        landing = Landing(place: place, reading: reading, spot: spot, count: (landing?.count ?? 0) + 1, asked: asked)
    }

    private func opened() {
        if restsOnList { writing = nil }
        problem = nil; adding = nil; viewing = nil; choosing = nil; sharedPage = nil
        going?.cancel(); goingTo = nil; pendingNotice = nil
        if let late = selection.flatMap({ files.untold.removeValue(forKey: $0) }) { problem = late.why; problemThread = late.thread }
        arrival = nil; lastDelivery = nil
        if let id = looking?.id, id != selection { looking = nil; drop(id) }
        guard let id = selection else { if restsOnList { keep.selection = nil }; return }
        starting = false
        // The page of a group stays while you go between chats. The chat with one person has only its own.
        if selected?.isDirect != false { showsGroup = false }
        keep.selection = id; if let group = selected.flatMap(group(of:)) { keep.lastGroup = group.id }
        if let chat = selected, let me = chat.me, chat.unread > 0 { newFrom[id] = me.readTo } else { newFrom[id] = nil }
        if thread != nil { showsInfo = false; enter(again: true) } else if showsInfo { refreshChatInfo() }
        if messages[id] == nil || newFrom[id] != nil { Task { await reload(id) } } else { markRead() }
    }

    // Open group chats can have drafts even if you haven't joined them. Look up only missing
    // destinations in the local directory. Looking for drafts must never visit a chat.
    func draftChat(_ id: Chat.ID) -> Chat? {
        if let chat = chat(id) { return chat }
        for group in groups where group.isActive {
            if let open = openChats[group.id]?.first(where: { $0.id == id }) { return open.chat(in: group) }
        }
        return nil
    }

    var missingDraftChats: Set<Chat.ID> {
        Set(keep.drafts.keys).union(keep.files.keys).reduce(into: Set<Chat.ID>()) { ids, place in
            let id = Self.parts(place).chat
            if draftChat(id) == nil, !isBlank(in: place) { ids.insert(id) }
        }
    }

    func findDraftChats() async {
        guard !missingDraftChats.isEmpty else { return }
        for group in groups where group.isActive && !group.isAlone {
            let prior = openChats[group.id]
            let list = try? await source.openChats(in: group.id, local: true)
            guard !Task.isCancelled else { return }
            if let list, openChats[group.id] == prior { openChats[group.id] = list }
            if missingDraftChats.isEmpty { return }
        }
    }

    public var showsDrafts = false
    var draftPlaces: [String] {
        Set(keep.drafts.keys).union(keep.files.keys).filter { place in
            draftChat(Self.parts(place).chat)?.canWrite == true && !isBlank(in: place)
        }.sorted()
    }

    /// Choosing a chat normally can go to a question or restore another thread.
    func resumeDraft(_ place: String) {
        let (id, thread) = Self.parts(place)
        guard let destination = draftChat(id), destination.canWrite, !isBlank(in: place) else { return }
        if destination.isOpen { looking = destination }
        going?.cancel(); goingTo = nil
        endSearch()
        showsInfo = false
        pauseEdit(in: place)
        // Enter only the requested thread, so another one isn't marked read on the way.
        if selection != id { keep.threads[id] = thread }
        show(id)
        if let thread { openThread(thread) } else { closeThread(); asked += 1 }
    }

    /// Opens a thread beside the chat, with its message box ready.
    public func openThread(_ id: Message.ID) { openThread(id, answering: nil) }
    func openThread(_ id: Message.ID, answering: Author?) {
        guard let chat = selection else { return }
        browsing = false; showsInfo = false; problem = nil
        asked += 1
        if keep.threads[chat] == id {
            let place = Self.place(chat, id)
            if let answering { forgetName(in: place); enteringFor = answering }
            return putName(in: place, answering: answering)
        }
        keep.threads[chat] = id
        enter(answering: answering)
    }
    public func closeThread() {
        guard let chat = selection, keep.threads[chat] != nil else { return }
        keep.threads[chat] = nil
        choosing = nil
        if restsOnList { uncovered() }
    }
    /// What was said in the chat while a thread covered it is new to you when you're back.
    private func uncovered() {
        if let chat = selected, let me = chat.me, chat.unread > 0, firstNew(in: chat.id, after: me.readTo) != nil { newFrom[chat.id] = me.readTo; setLine(in: chat.id) }
        markRead()
    }
    /// What Esc does in a message box.
    func closePanel() { closeThread(); showsInfo = false }

    /// A thread you open starts at its newest reply. One that comes back with its chat is where you left it.
    private func enter(again: Bool = false, answering: Author? = nil) {
        guard let place = openPlace, let chat = selection else { return }
        if !again { readingAt[place] = nil; forgetPart(place) }
        newFrom[place] = nil; entering = place; enteringFor = answering; choosing = nil
        // The message you point at is there at once.
        if messages[place] == nil, let first = messages[chat]?.first(where: { $0.id == thread }) { messages[place] = [first] }
        forgetName(in: place); putName(in: place, answering: answering)
        Task { await reload(place) }
    }

    /// Opens a chat from its notification, with the thread it was about.
    public func open(notified id: Chat.ID, thread: Message.ID? = nil) {
        // A tap can come before the first list, or before the news that someone added you.
        guard phase != .loading, chats.contains(where: { $0.id == id }) else {
            pendingNotice = (id, thread)
            if phase != .loading { Task { await refreshGroups() } }
            return
        }
        showsInfo = false
        adding = nil
        viewing = nil
        // You asked for what was just said, and not for where you were.
        if selection != id { readingAt[id] = nil; scrolledUp.remove(id); forgetPart(id) }
        // It has all of the screen, also when the thread you had open there would come back with it.
        if thread == nil, let question = opensAt(id) { if selection == id { closeThread() } else { keep.threads[id] = nil }; return go(to: question, asked: true) }
        show(id)
        if let thread { openThread(thread) } else { closeThread() }
    }
    private func openPending() {
        guard phase == .ready, let at = pendingNotice, chats.contains(where: { $0.id == at.chat }) else { return }
        open(notified: at.chat, thread: at.thread)
    }
    func show(_ id: Chat.ID, browsing: Bool = false) { move { self.browsing = browsing; selection = id }; unmark(id) }
    /// Opens a chat from the list with its Chat Info.
    func showInfo(of id: Chat.ID) {
        guard chat(id) != nil else { return }
        show(id); showsInfo = true; showsGroup = false
    }
    /// Only you, and nothing said.
    func isEmpty(_ chat: Chat) -> Bool { chat.isJustYou && !(messages[chat.id] ?? []).contains(where: \.isTalk) }

    /// Opens the chat above or below in the list.
    public func step(_ by: Int, browsing: Bool = false) {
        self.browsing = browsing
        let list = visibleChats, from = goingTo ?? selection
        guard !list.isEmpty else { return }
        let i = list.firstIndex { $0.id == from } ?? (by > 0 ? -1 : list.count)
        openFromList(list[min(max(i + by, 0), list.count - 1)].id, browsing: browsing)
    }

    // MARK: Reading

    /// Reading something is enough to mark it read: the window is in front and scrolled to the newest message.
    func scrolled(toBottom: Bool, in place: String) {
        guard toBottom else { scrolledUp.insert(place); return }
        scrolledUp.remove(place)
        if let landing, landing.asked, landing.place == place { self.landing = nil; readingAt[place] = nil }
        if place == selection { markRead() } else if place == openPlace { markThreadRead() }
    }

    public func isLooking(at id: Chat.ID) -> Bool { isWatching && selection == id && !isAway }
    /// Check again at delivery. A read may arrive while the system asks for permission.
    func shouldNotify(_ id: Chat.ID) -> Bool {
        !isLooking(at: id) && chats.contains { $0.id == id && $0.isUnread }
    }
    /// Seeing the chat answers its notification.
    private func looked() { if let id = selection, isLooking(at: id) { notifier?.clear(id); notifier?.looked(at: id) } }

    /// The latest reading on its way. A mark made now waits for it, or it would be taken away again.
    @ObservationIgnored private var reading: Task<Void, Never>?
    private func markRead() {
        guard isWatching, atBottom, !isCovered, !isAway, let chat = selected, chat.isActive, let me = chat.me, messages[chat.id] != nil, hasLater[chat.id] != true,
              chat.head > me.readTo else { return }
        notifier?.clear(chat.id)
        reading = Task { if let after = try? await source.read(chat.id, to: chat.head) { merge(after) } }
    }

    /// How far the command has said what is new in a thread. Reading past that would lose the line above it.
    @ObservationIgnored private var told: [String: Int64] = [:]
    /// The same for the open thread. Reading the chat says nothing about it.
    private func markThreadRead() {
        guard isWatching, threadAtBottom, !isAway, let chat = selected, chat.isActive, let thread, let place = openPlace, entering != place, hasLater[place] != true,
              let told = told[place], let last = messages[place]?.dropFirst().last(where: { ($0.pos ?? .max) <= told && $0.from?.isMe != true })?.pos, last > threadRead[place] ?? 0 else { return }
        notifier?.clear(chat.id)
        let previous = threadRead[place]
        threadRead[place] = last
        Task {
            do {
                let after = try await source.read(thread: thread, in: chat.id, to: last)
                merge(after)
                await refreshThreads(chat.id)
            } catch {
                if threadRead[place] == last { threadRead[place] = previous }
            }
        }
    }

    /// Going to a chat answers the reminder to come back to it. A chat marked while it is open keeps its mark until then.
    private func unmark(_ id: Chat.ID) { if let chat = chats.first(where: { $0.id == id }), chat.markedUnread == true { setRead(id, true) } }

    func setRead(_ id: Chat.ID, _ read: Bool) {
        guard let chat = chats.first(where: { $0.id == id }), chat.isActive else { return }
        if read { notifier?.clear(id) }
        change { [source, reading] in
            if read { return try await source.read(id, to: nil) }
            await reading?.value
            return try await source.markUnread(id)
        }
    }

    func setPinned(_ id: Chat.ID, _ on: Bool) { change { [source] in try await source.pin(id, on) } }

    /// For everyone in the chat.
    public func setPaused(_ id: Chat.ID, _ on: Bool) { change { [source] in try await source.pause(id, on) } }

    private func change(_ work: @escaping @Sendable () async throws -> Chat) {
        problem = nil
        Task { do { merge(try await work()) } catch { problem = ChatProblem.of(error).message } }
    }

    /// Takes a reply from the command without letting an older answer undo a newer event.
    private func merge(_ chat: Chat) {
        if isOlder(chat) { return }
        if let old = chats.first(where: { $0.id == chat.id }), old.head > chat.head, old.isActive { return }
        chats = sorted(chats.filter { $0.id != chat.id } + [chat])
    }

    // MARK: Talking

    /// Sends what is written in the chat, or in one of its threads.
    public func send(in thread: Message.ID? = nil) async {
        // You may go elsewhere meanwhile. The words are for the chat they were written in.
        var chat = selected
        // Writing in an open chat joins it.
        if let looking, selection == looking.id {
            let place = Self.place(looking.id, thread)
            guard !(keep.drafts[place] ?? "").allSatisfy(\.isWhitespace) || !waiting(in: place).isEmpty else { return }
            guard await joinOpen() else { if selection == looking.id { problemThread = thread }; return }
            chat = chats.first { $0.id == looking.id }
        }
        guard let chat, chat.isActive else { return }
        guard let me = chat.me else {
            problem = "Your name isn’t set in this chat yet. Add your name in Settings and try again."
            problemThread = thread
            return
        }
        let place = Self.place(chat.id, thread)
        // A picture pasted a moment ago goes with the words. If it turns out that it can't, they wait too, and you decide.
        let refused = files.refused[place]
        await files.copying[place]?.value
        guard files.refused[place] == refused, await finishMarks(in: place), marking?.place != place else { return }
        let draft = keep.drafts[place] ?? "", list = keep.lists[place], carried = waiting(in: place), text = NumberedList.sent(draft, at: list), also = thread != nil && keep.alsoToChat.contains(place), page = preview(in: place), without = goesWithoutPreview(in: place) ? keep.noPreview[place] : nil
        guard !isBlank(in: place) else { return }
        problem = nil
        // On screen at once. The command may be waiting on a slow connection.
        let quoted = thread == nil ? nil : messages[place]?.first, places = also ? [place, chat.id] : [place]
        let id = Message.makeID()
        let placeholder = Message(id: id, chat: chat.id, at: now().milliseconds, kind: "message",
                                  from: Author(seat: me.seat, name: me.name, label: me.label, icon: me.icon, mine: true), text: text.printable(lines: true),
                                  replyTo: quoted.map { .init(id: $0.id, from: $0.from?.label, seat: $0.from?.seat, agent: $0.from?.agent, excerpt: $0.gist) }, thread: thread, inChat: thread == nil || also, pending: true,
                                  files: carried.isEmpty ? nil : carried.map(\.attachment), preview: page, summary: Message.summary(carried.map(\.attachment)), local: true)
        for place in places {
            messages[place, default: []].append(placeholder)
            newFrom[place] = nil
            if hasLater[place] == true { Task { await toNewest(place) } }
        }
        if selection == chat.id { arrival = Arrival(id: id, at: .now, from: carried.isEmpty ? .box(place) : .someone); lastDelivery = .now }
        sends[place, default: 0] += 1
        keep.drafts[place] = nil; keep.named[place] = nil; keep.files[place] = nil; keep.noPreview[place] = nil; previews[place] = nil; keep.alsoToChat.remove(place)
        await adds?.value
        do {
            let sent = carried.isEmpty ? try await source.send(text, to: chat.id, replyingTo: thread, alsoToChat: also, id: id, preview: without == nil)
                : try await source.send(text, files: carried.map(self.place), to: chat.id, replyingTo: thread, alsoToChat: also, id: id, preview: without == nil, frames: carried.contains { $0.frame != nil } ? carried.map(\.frame) : nil)
            files.carry(placeholder, to: sent); drop(carried)
            insert(answer: sent)
            // You're now waiting for an answer, so this is when being told about one makes sense. macOS asks only once.
            if !chat.isJustYou { notifier?.ask() }
        } catch {
            // Give the words and files back only if the command never accepted it.
            var settled = false
            for place in places {
                if messages[place]?.contains(where: { $0.id == placeholder.id && !$0.isPlaceholder }) == true { settled = true }
                messages[place]?.removeAll { $0.id == placeholder.id && $0.isPlaceholder }
            }
            guard !settled else { return }
            keep.drafts[place] = [draft, keep.drafts[place] ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
            keep.lists[place] = list; keep.noPreview[place] = without; previews[place] = page
            if !carried.isEmpty { keep.files[place] = carried + waiting(in: place) }
            if also { keep.alsoToChat.insert(place) }
            problem = ChatProblem.of(error).message; problemThread = thread
        }
    }

    // MARK: Starting and joining

    /// The one you chose for every chat, or the last you chose for any. Someone who started from a command line has one in their chats.
    var knownIcon: String? {
        [profile.icon, keep.icon].compactMap { $0 }.first { !$0.isEmpty } ?? chats.lazy.filter(\.isActive).compactMap(\.me?.icon).first { !$0.isEmpty }
    }
    /// The icon you usually have, chosen once.
    func usualIcon() -> String {
        if let knownIcon { return knownIcon }
        let icon = IconCatalog.pick(for: .person, id: UUID().uuidString, taken: [])
        keep.icon = icon
        return icon
    }

    /// Asks for the link.
    func beginJoining() { move { joining = Joining(link: "") } }

    /// The first chat of all.
    public func start() async {
        let name = keep.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !isStarting else { return }
        isStarting = true; problem = nil; removalNotice = nil
        defer { isStarting = false }
        do {
            try await introduce(name)
            enter(try await source.start("", name: name, icon: usualIcon()))
        } catch { problem = ChatProblem.of(error).message }
    }

    /// Finds the link in what was sent, which may have words around it. The web page can also wrap one in the app's own scheme. Anything else is ignored.
    /// A link copied from a browser's address bar can have a slash before the #.
    public nonisolated static func link(in text: String) -> String? {
        // iOS writes the # as %23 when it opens an address inside the app's own scheme.
        let text = text.replacingOccurrences(of: #"/join(/?)%23"#, with: "/join$1#", options: .regularExpression)
        guard let found = text.range(of: ##"https?://[^\s<>"#?]*/join/?#[A-Za-z0-9_-]+"##, options: .regularExpression) else { return nil }
        return String(text[found])
    }

    private static let badLink = "That isn’t a Hilltop link. Copy the whole link and try again."

    /// Every link ends in 32 random bytes, which is 43 characters. Fewer means it is still being typed.
    nonisolated static func isWhole(_ text: String) -> Bool { link(in: text).flatMap(URL.init(string:))?.fragment.map { $0.count >= 43 } ?? false }

    public func open(link: String) async {
        guard let link = Self.link(in: link) else {
            move { joining = Joining(link: "", problem: Self.badLink) }
            return
        }
        problem = nil
        move { joining = Joining(link: link, busy: true) }
        do {
            let invitation = try await source.look(at: link)
            guard joining?.link == link else { return }
            if chats.contains(where: { $0.id == invitation.chat && $0.isActive }) { return show(invitation.chat) }
            joining = Joining(link: link, invitation: invitation,
                              icon: IconCatalog.pick(for: .person, id: link, usual: usualIcon(), taken: (invitation.iconsTaken ?? []) + [invitation.face]))
        } catch {
            guard joining?.link == link else { return }
            let problem = ChatProblem.of(error)
            joining = Joining(link: link, problem: problem.code == "bad_link" ? Self.badLink : problem.message, used: problem.code == "link_used")
        }
    }

    public func join() async {
        guard var j = joining, let invitation = j.invitation, !j.busy else { return }
        if invitation.ownDevice == true {
            j.busy = true; j.problem = nil; joining = j
            do {
                await arrive(in: try await source.join(j.link, name: "", icon: ""))
            } catch { refuse(j, error) }
            return
        }
        let name = keep.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        j.busy = true; j.problem = nil; joining = j
        do {
            try await introduce(name)
            await arrive(in: await withOwnIcon(try await source.join(j.link, name: name, icon: j.icon), j.icon))
        } catch { refuse(j, error) }
    }
    /// An invitation may be days old. Go by who is here now.
    func withOwnIcon(_ chat: Chat, _ icon: String? = nil) async -> Chat {
        // A drawn icon would take the place of your picture.
        guard chat.me?.picture == nil else { return chat }
        let taken = chat.others.compactMap(\.icon)
        guard let icon = icon ?? chat.me?.icon, taken.contains(icon) else { return chat }
        let free = IconCatalog.pick(for: .person, id: chat.me?.id ?? chat.id, taken: taken)
        return (try? await source.setIcon(free, in: chat.id, agent: nil)) ?? chat
    }

    private func refuse(_ j: Joining, _ error: Error) {
        let problem = ChatProblem.of(error)
        // Used by someone while it was open here, so there is nothing left to join.
        if problem.code == "link_used" { joining = Joining(link: j.link, problem: problem.message, used: true); return }
        var j = j
        j.busy = false; j.problem = problem.message; joining = j
    }

    /// The first name you give is yours everywhere. Once you're in a chat, another one is only for the chat you give it to.
    private func introduce(_ name: String) async throws {
        guard profile.name.isEmpty || !chats.contains(where: \.isActive) else { return }
        try await source.setName(name)
        profile.name = name
    }

    /// Its group comes first. You may have been in that before, and it still shows as over.
    func arrive(in chat: Chat) async { if chat.group != nil { await refreshGroups() }; enter(chat) }
    func enter(_ chat: Chat) {
        update(chat)
        if !profile.name.isEmpty { keep.name = profile.name }
        browsing = false; search = ""; removalNotice = nil; arrivalMode = nil
        if showsGroup { showsInfo = false }
        move { selection = chat.id }
    }

    /// Agents join from a command line, which has no pictures to choose from. Yours get one here.
    private func giveIcons() {
        for chat in chats where chat.isActive {
            for m in chat.members where m.mine == true && (m.icon ?? "").isEmpty && m.picture == nil && iconsAsked.insert(chat.id + m.id).inserted {
                let icon = chat.icons[m.id]!
                Task { if let after = try? await source.setIcon(icon, in: chat.id, agent: m.agent) { merge(after) } }
            }
        }
    }

    // MARK: Notifications

    private func refreshAttention() { if selected?.isActive == true { changeAttention(nil) } }
    func changeAttention(_ change: AttentionChange?) {
        guard let id = selection else { return }
        Task {
            do { attention[id] = try await source.attention(in: id, change) } catch { if change != nil { problem = ChatProblem.of(error).message } }
        }
        // Choosing to be told about something is another good moment to ask.
        if case .mode(let mode) = change, mode != "nothing" { notifier?.ask() }
    }

    // MARK: You

    /// What is wrong with the name you're changing to.
    private(set) var nameProblem: String?
    /// You typed in the name just now. One left over from before you quit waits for you, and isn't used until you say so.
    @ObservationIgnored private var namedNow = false
    public func draftMyName(_ name: String?) {
        let draft = name == profile.name ? nil : name
        guard draft != keep.myName else { return }
        keep.myName = draft; namedNow = draft != nil; nameProblem = nil
    }

    /// Changes your name in every chat.
    public func useMyName() async {
        guard let draft = keep.myName else { return }
        namedNow = false
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        // You may have typed on while it was saved.
        func done() { if keep.myName == draft { keep.myName = nil } }
        guard !name.isEmpty, name != profile.name else { return done() }
        do { try await source.setName(name) } catch {
            if keep.myName == draft { nameProblem = ChatProblem.of(error).message }
            return
        }
        profile.name = name; keep.name = name; done()
        await load()
    }
    /// When you leave the field or close Settings.
    func finishMyName() async { if namedNow { await useMyName() } }
    func setUsualIcon(_ icon: String) async -> String? {
        do { try await source.setUsualIcon(icon) } catch { return ChatProblem.of(error).message }
        profile.icon = icon; profile.picture = nil
        await load()
        return nil
    }
    /// A picture in place of your icon, in every chat. The file is a square one that was made for this, and goes afterwards.
    func setUsualPicture(_ file: URL) async -> String? {
        defer { try? FileManager.default.removeItem(at: file) }
        do { profile = try await source.setUsualPicture(file) } catch { return ChatProblem.of(error).message }
        await load()
        return nil
    }

    // MARK: People and the chat itself

    public func setIcon(_ icon: String, in id: Chat.ID? = nil) async {
        guard let id = id ?? selection else { return }
        keep.icon = icon
        await change { try await self.source.setIcon(icon, in: id, agent: nil) }
    }
    func setPicture(_ file: URL, in id: Chat.ID? = nil) async {
        guard let id = id ?? selection else { return }
        await change { try await self.source.setPicture(file, in: id, agent: nil) }
        try? FileManager.default.removeItem(at: file)
    }
    /// For a chat that is all of its group.
    func setGroupIcon(_ icon: NewGroupIcon, ofChat id: Chat.ID) async { await change { try await self.source.setGroupIcon(icon, ofChat: id) } }
    /// The names on their way. Leaving the field and closing Chat Info can both ask for the same one.
    @ObservationIgnored private var renaming: [Chat.ID: String] = [:]
    public func rename(_ id: Chat.ID? = nil, to title: String) async {
        guard let chat = id.map({ id in chats.first { $0.id == id } }) ?? selected, title != chat.savedTitle, renaming[chat.id] != title,
              !title.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        renaming[chat.id] = title
        defer { if renaming[chat.id] == title { renaming[chat.id] = nil } }
        await change {
            let renamed = try await self.source.rename(chat.id, to: title)
            if self.keep.nameDrafts[chat.id] == title { self.keep.nameDrafts[chat.id] = nil }
            return renamed
        }
    }
    /// An open chat you left, here or on another device, or were taken out of, is one you can look inside like any other. If it is open, you stay there.
    func lookAgain(at chat: Chat) async -> Bool {
        do { try await source.forget(chat.id) } catch { problem = ChatProblem.of(error).message; return false }
        let stays = selection == chat.id
        forgotten.insert(chat.id)
        if stays { looking = chat }
        chats.removeAll { $0.id == chat.id }; newFrom[chat.id] = nil
        // What was loaded stops where you left.
        if stays { await reload(chat.id) } else { drop(chat.id) }
        return true
    }
    /// Leaves the open chat, or another one in the list without going to it.
    public func leave(_ id: Chat.ID? = nil) async {
        guard let id = id ?? selection, let chat = chats.first(where: { $0.id == id }), chat.isActive else { return }
        if id == selection { showsInfo = false }
        // An open chat you leave is one you can look inside and join again, so there is nothing left to delete.
        if chat.listed == true, let group = group(of: chat) {
            problem = nil
            do { _ = try await source.leave(chat.id) } catch { problem = ChatProblem.of(error).message; return }
            _ = await lookAgain(at: OpenChat(id: id, title: chat.title, members: chat.others.map { Author(seat: $0.seat, agent: $0.agent, name: $0.name, label: $0.label, icon: $0.icon) }, lastAt: chat.lastAt).chat(in: group))
            return
        }
        await change { try await self.source.leave(chat.id) }
    }
    public func remove(_ member: Member, from id: Chat.ID? = nil) async {
        guard let id = id ?? selection else { return }
        await change { [source] in
            member.isMyAgent ? try await source.dismiss(agent: member.agent ?? member.name, from: id) : try await source.remove(seat: member.seat, from: id)
        }
    }
    /// The open chat just took the place of one that was deleted. The second press of a double-click on Delete Chat isn't meant for what is beside Send, or Send itself.
    private(set) var tookPlace = false
    /// Deletes the open chat, or another one in the list without going to it.
    public func forget(_ id: Chat.ID? = nil) async {
        guard let id = id ?? selection, let chat = chats.first(where: { $0.id == id }), !chat.isActive else { return }
        do {
            try await source.forget(chat.id)
            removeChats([chat.id])
        } catch { problem = ChatProblem.of(error).message }
    }
    /// They're gone, with everything kept for them.
    func removeChats(_ gone: [Chat.ID]) {
        forgotten.formUnion(gone)
        chats.removeAll { gone.contains($0.id) }
        for id in gone {
            forgetShared(id); drop(id)
            for place in Set(keep.drafts.keys).union(keep.named.keys).union(keep.edits.keys).union(keep.unsaved.keys) where Self.parts(place).chat == id { keep.drafts[place] = nil; keep.named[place] = nil; keep.edits[place] = nil; keep.unsaved[place] = nil; keep.alsoToChat.remove(place) }
            for place in keep.files.keys where Self.parts(place).chat == id { drop(waiting(in: place)); keep.files[place] = nil }
            keep.answering = keep.answering.filter { $0.value.chat != id }
            keep.greeted[id] = nil; keep.threads[id] = nil; keep.replies[id] = nil; keep.statusDrafts[id] = nil; keep.nameDrafts[id] = nil; keep.newChats[id] = nil
        }
        // You may have gone to another chat meanwhile.
        if let id = selection, gone.contains(id) {
            selection = restsOnList ? nil : chats.first?.id
            tookPlace = true
            Task { try? await Task.sleep(for: .milliseconds(700)); tookPlace = false }
        }
    }

    private func change(_ act: () async throws -> Chat) async {
        problem = nil
        do { let chat = try await act(); update(chat); await reload(chat.id) } catch { problem = ChatProblem.of(error).message }
    }

    /// Makes a link. Nothing is made until someone asks to copy or share one.
    public func makeLink(sharingEverything: Bool, in place: String? = nil) async -> InviteLink? {
        guard let place = place ?? selection else { return nil }
        problem = nil
        do {
            let link = try await source.invite(to: place, sharingEverything: sharingEverything)
            refreshLinks(for: place)
            return link
        } catch { problem = ChatProblem.of(error).message; return nil }
    }
    public func agentPrompt(for chat: Chat.ID? = nil) async -> String? {
        guard let chat = chat ?? selection else { return nil }
        problem = nil
        do {
            let text = try await source.agentPrompt(for: chat)
            refreshLinks()
            return text
        } catch { problem = ChatProblem.of(error).message; return nil }
    }
    public func revoke(_ link: InviteLink, in place: String? = nil) async {
        guard let place = place ?? selection else { return }
        do { try await source.revoke(link.id, in: place); links[place]?.removeAll { $0.id == link.id } } catch { problem = ChatProblem.of(error).message }
        refreshLinks(for: place)
    }
    /// Of a chat, or of a whole group.
    func refreshLinks(for place: String? = nil) {
        guard let id = place ?? selection, chat(id)?.isActive == true || group(id)?.isActive == true else { return }
        Task { if let all = try? await source.links(in: id) { links[id] = all.filter { $0.state == "open" } } }
    }

    // MARK: Remembering

    private func scheduleSave() {
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { self?.saveNow() }
        }
    }
    @discardableResult public func saveNow() -> Bool { saving?.cancel(); return keep.save(file) }

    /// Quits, installs the update and opens again. Unsent words come back as they were.
    public func restartToUpdate() {
        guard update.isReady else { return }
        if namedNow { Task { await finishMyName(); restartToUpdate() }; return }
        if saveNow() { updater?.restart() } else { problem = "Hilltop couldn’t save your drafts, so it didn’t restart. Check that your disk isn’t full and try again." }
    }
}
