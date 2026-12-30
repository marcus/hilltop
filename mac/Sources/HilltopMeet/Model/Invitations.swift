import Foundation

public protocol InvitationSource: Sendable {
    /// Asks the person with this username into a group, or into a chat by itself.
    func invite(username: String, to chat: Chat.ID, sharingEverything: Bool) async throws
    /// Asks someone you know, by their contact, with a message in the chat between you.
    func invite(person contact: String, to chat: Chat.ID, sharingEverything: Bool) async throws
    func invitations() async throws -> [PersonalInvitation]
    /// Joins, and gives the chat you're in then. Without a name you go by the one you have everywhere.
    func accept(_ invitation: PersonalInvitation.ID, name: String?) async throws -> Chat
    /// That group can't ask you again. Nobody is told.
    func ignore(_ invitation: PersonalInvitation.ID) async throws
    /// Whether people who know your username can invite you.
    func setOpenToInvitations(_ on: Bool) async throws -> AccountView
}

extension CommandSource {
    public func invite(username: String, to chat: Chat.ID, sharingEverything: Bool) async throws {
        let _: Ignored = try await run(["invite", chat, "--username", username, "--history", sharingEverything ? "all" : "now"])
    }
    public func invite(person contact: String, to chat: Chat.ID, sharingEverything: Bool) async throws {
        let _: Ignored = try await run(["invite", chat, "--to", contact, "--history", sharingEverything ? "all" : "now"])
    }
    public func invitations() async throws -> [PersonalInvitation] { let found: [PersonalInvitation] = try await run(["invitations"]); return found.map(\.printable) }
    public func accept(_ invitation: PersonalInvitation.ID, name: String?) async throws -> Chat { let chat: Chat = try await run(["accept", invitation] + (name.map { ["--name", $0] } ?? [])); return chat.printable }
    public func ignore(_ invitation: PersonalInvitation.ID) async throws { let _: Ignored = try await run(["ignore", invitation]) }
    public func setOpenToInvitations(_ on: Bool) async throws -> AccountView { let now: AccountView = try await run(["account", "invitations", on ? "on" : "off"]); return now.printable }
}

extension ChatStore {
    /// Someone who chose a username only to sign in is asked once whether others may use it.
    var asksAboutInvitations: Bool { account.signedIn && account.askInvitations == true }
    /// The list is in sight, so a new one shows there.
    var seesInvitations: Bool { isWatching && joining == nil && (!restsOnList || selection == nil) }

    func refreshInvitations() async {
        guard account.signedIn else { return forgetInvitations() }
        // One that comes or goes meanwhile is newer than the answer.
        var before: Int, now: [PersonalInvitation]
        repeat {
            before = asks
            guard let list = try? await source.invitations(), account.signedIn else { return }
            now = list
        } while asks != before
        for old in invitations where !now.contains(where: { $0.id == old.id }) { notifier?.clear(invitation: old.id) }
        invitations = now.filter { !ignoring.contains($0.id) }
    }
    func forgetInvitations() {
        for old in invitations { notifier?.clear(invitation: old.id) }
        invitations = []; invitationProblem = nil
    }
    func arrived(_ invitation: PersonalInvitation) {
        if invitation.isGone {
            // One you just pressed stays to say why it can't be joined, until you ignore it.
            if invitationProblem?.id != invitation.id { drop(invitation: invitation.id) }
            return
        }
        guard !invitations.contains(where: { $0.id == invitation.id }), !ignoring.contains(invitation.id) else { return }
        invitations.insert(invitation, at: 0)
        if !seesInvitations { notifier?.show(invitation) }
    }
    /// Where they are: at the top of the list.
    func showInvitations() {
        search = ""
        move { if restsOnList { selection = nil; showsInfo = false; adding = nil; viewing = nil } }
    }
    private func drop(invitation id: PersonalInvitation.ID) {
        invitations.removeAll { $0.id == id }; notifier?.clear(invitation: id)
        if invitationProblem?.id == id { invitationProblem = nil }
    }

    /// Joins, and goes there. A notification can ask for it before the first list has come.
    func accept(_ id: PersonalInvitation.ID) async {
        if phase == .loading { pendingInvitation = id; return }
        guard accepting == nil else { return }
        accepting = id; invitationProblem = nil
        defer { accepting = nil }
        do {
            let chat = await withOwnIcon(try await source.accept(id, name: profile.name.isEmpty ? account.username : nil))
            await refreshGroups()
            drop(invitation: id)
            enter(chat)
        } catch { invitationProblem = (id, ChatProblem.of(error).message) }
    }
    /// It goes at once, and comes back if that couldn't be said.
    func ignore(_ id: PersonalInvitation.ID) async {
        let place = invitations.firstIndex { $0.id == id }, was = place.map { invitations[$0] }
        ignoring.insert(id); drop(invitation: id)
        do { try await source.ignore(id) } catch {
            if ChatProblem.of(error).code == "no_invitation" { return }
            ignoring.remove(id)
            if let place, let was, !invitations.contains(was) { invitations.insert(was, at: min(place, invitations.count)) }
            invitationProblem = (id, ChatProblem.of(error).message)
        }
    }

    /// Also answers the question about it.
    func setOpenToInvitations(_ on: Bool) async {
        let was = account
        account.openToInvitations = on; account.askInvitations = nil; accountProblem = nil
        do { account = try await source.setOpenToInvitations(on) } catch { account = was; accountProblem = ChatProblem.of(error).message }
    }

    /// Joins the group a message asks you into. Gives back what went wrong.
    func join(asked m: Message) async -> String? {
        guard let invitation = m.invitation else { return nil }
        do {
            let chat = try await source.join(invitation.url, name: profile.name.isEmpty ? keep.name : profile.name, icon: usualIcon())
            await arrive(in: await withOwnIcon(chat))
            // Its button leads there from now on.
            await reload(m.chat)
            return nil
        } catch { return ChatProblem.of(error).message }
    }
    /// As people write them: “ @sam ”.
    static func username(_ typed: String) -> String { String(typed.trimmingCharacters(in: .whitespacesAndNewlines).drop { $0 == "@" }) }
}
