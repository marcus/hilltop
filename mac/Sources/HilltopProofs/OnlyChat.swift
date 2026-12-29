import AppKit
@testable import HilltopMeet
import SwiftUI

/// Letting someone in to only chat, what everyone sees of it, and what they see themselves.
@MainActor func onlyChat(to out: URL) async throws {
    let source = await Sample.guests(), s = await store(source); await source.configureAccount(username: "sam"); await s.refreshAccount()
    func window(_ s: ChatStore, _ name: String, _ size: NSSize = NSSize(width: 980, height: 680)) async throws { try await Task.sleep(for: .milliseconds(150)); try await shoot(MainWindow(store: s), name, to: out, size: size) }
    func popover(_ s: ChatStore, _ name: String, on: Bool = false, _ size: NSSize = NSSize(width: 288, height: 380), large: Bool = false, showing: ChatStore.AddPopover = .both) async throws {
        try await shoot(AddPopover(store: s, chat: s.selected!, showing: showing, onlyChat: on).frame(maxHeight: .infinity, alignment: .top).background(Color(nsColor: .windowBackgroundColor)).modifier(Themed()).dynamicTypeSize(large ? .accessibility3 : .large), name, to: out, size: size)
    }
    s.show("kart"); try await popover(s, "invite-off"); try await popover(s, "invite-on", on: true)
    try await popover(s, "invite-on-large-text", on: true, NSSize(width: 520, height: 680), large: true)
    await source.fail(with: ChatProblem(code: "offline", message: "Hilltop has to reach the server to say who can only chat. Check your connection and try again."))
    _ = await s.makeLink(sharingEverything: false, onlyChat: true); try await popover(s, "invite-refused", on: true, NSSize(width: 288, height: 440)); await source.fail(with: nil); s.problem = nil
    s.show("Mika"); try await popover(s, "invite-older-server")
    s.show("kart"); try await popover(s, "agent", on: true, showing: .agent); s.show("Mika"); try await popover(s, "agent-older-server", showing: .agent)

    _ = await s.makeLink(sharingEverything: false, onlyChat: true, in: "kart"); s.showInfo(of: "kart"); try await window(s, "info-general")
    s.showInfo(of: "tracks"); try await window(s, "info-chat"); try await window(s, "info-chat-minimum", NSSize(width: 760, height: 520))
    try await shoot(MainWindow(store: s).environment(\.dynamicTypeSize, .accessibility3), "info-chat-large-text", to: out, size: NSSize(width: 980, height: 960))
    s.showInfo(ofGroup: "g-kart"); try await window(s, "group-page")

    // The same for whoever can only chat.
    let you = await store(await Sample.guests(you: true))
    you.show("sound"); try await window(you, "you"); you.showInfo(of: "sound"); try await window(you, "you-info"); you.showInfo(of: "kart"); try await window(you, "you-info-general")
    you.showInfo(ofGroup: "g-kart"); try await window(you, "you-group-page")
    // It began while they were inviting someone.
    let late = await Sample.guests(), told = await store(late)
    told.invite(to: "sound"); await late.limit("Sam", in: "g-kart"); await told.refreshGroups(); try await window(told, "you-told")
}
