import Foundation

/// One of your agents, in whatever chats it is and on whichever of your devices it lives.
public struct MyAgent: Codable, Identifiable, Equatable, Sendable {
    /// Two devices can each have a Wren.
    public var id: String
    public var name: String
    public var icon: String?
    /// Where the picture it has in place of that is.
    public var picture: String?
    /// The name of the device it lives on.
    public var device: String?
    /// On this one.
    public var here: Bool?
    /// Left out when nobody can know, as for one on another device.
    public var listening: Bool?

    /// Under its name in a list.
    var detail: String? {
        let parts = [place, listening == false ? Member.notListening : nil].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    var place: String? { here == true ? "On this \(Self.device)" : device }
    #if os(macOS)
    private static let device = "Mac"
    #else
    private static let device = "device"
    #endif
    /// As a member, for all that shows one.
    var member: Member { Member(seat: "mine", agent: name, name: name, icon: icon, picture: picture, kind: .agent, mine: true) }
}

public protocol AgentSource: Sendable {
    /// Yours, anywhere.
    func agents() async throws -> [MyAgent]
    /// Puts one of yours in a chat. It comes by itself, also from another of your devices once that is on.
    func bring(_ agent: MyAgent, to chat: Chat.ID) async throws -> Chat
}

extension CommandSource {
    public func agents() async throws -> [MyAgent] { let found: [MyAgent] = try await run(["agents"]); return found.map(\.printable) }
    public func bring(_ agent: MyAgent, to chat: Chat.ID) async throws -> Chat { let now: Chat = try await run(["bring", chat, agent.id]); return now.printable }
}
extension MyAgent {
    var printable: MyAgent { var a = self; a.name = name.printable(); a.device = device?.printable(); return a }
}

extension Member {
    /// Each stays on one line.
    static let notListening = "Not\u{a0}listening", notHere = "Not\u{a0}here\u{a0}yet"
    /// How the command takes a member whose name others may have too.
    var address: String { agent.map { seat + ":" + $0 } ?? seat }
    /// Why an agent may not answer: its computer hasn't been on since it was added, or nothing there listens for it.
    var absence: String? { kind != .agent ? nil : waiting == true ? Self.notHere : listening == false ? Self.notListening : nil }
    /// Beside its name where you pick one: whose it is, and whether it can answer.
    var whose: String? { let parts = [ownership, absence].compactMap { $0 }; return parts.isEmpty ? nil : parts.joined(separator: " · ") }
}

extension [Member] {
    /// The person an agent belongs to. One on its own computer has a seat of its own and only names them. When two people share that name, nobody can tell.
    func human(of agent: Member) -> Member? {
        let people = filter { $0.kind == .person }, named = people.filter { $0.name == agent.owner }
        return people.first { $0.seat == agent.seat } ?? (named.count == 1 ? named[0] : nil)
    }
    /// The agents among these IDs whose human wouldn't be there. An unlisted chat can't have them, because they run on that person's computer.
    func stranded(_ picked: [Member.ID], beside present: [Member] = []) -> [Member] {
        filter { m in picked.contains(m.id) && isStranded(m, picked, beside: present) }
    }
    func isStranded(_ m: Member, _ picked: [Member.ID], beside present: [Member] = []) -> Bool {
        guard m.kind == .agent, let human = human(of: m) else { return false }
        return !human.isMe && !picked.contains(human.id) && !present.contains { $0.id == human.id }
    }
    /// People first. Agents come after them, in the same order.
    var peopleFirst: [Member] { filter { $0.kind == .person } + filter { $0.kind == .agent } }
}

/// A name that can follow @. An agent of the group that isn't in the chat comes with it.
struct Mention: Identifiable, Equatable {
    let member: Member
    var adds = false
    var id: Member.ID { member.id }
    var label: String { adds ? "Add \(member.name)" : member.name }
    var spoken: String { adds ? "Add \(member.label) and mention it" : "Mention \(member.label)" }

    /// The range of an unfinished @name that ends at this place. In front of a letter there is a name already, such as the one a reply begins with.
    static func range(in s: NSString, before place: Int) -> NSRange? {
        func isLetter(_ i: Int) -> Bool { UnicodeScalar(s.character(at: i)).map(CharacterSet.alphanumerics.contains) == true }
        let at = s.range(of: "@", options: .backwards, range: NSRange(location: 0, length: place)).location
        guard at != NSNotFound, place - at <= 40, at == 0 || !isLetter(at - 1), place == s.length || !isLetter(place) else { return nil }
        let typed = NSRange(location: at, length: place - at)
        return s.substring(with: typed).contains("\n") ? nil : typed
    }
}

extension ChatStore {
    func refreshAgents() async { if let now = try? await source.agents() { agents = now } }
    /// Yours that aren't in this chat.
    func agents(outside chat: Chat) -> [MyAgent] { agents.filter { a in !chat.members.contains { $0.isMyAgent && $0.name == a.name } } }
    func bring(_ agent: MyAgent, to chat: Chat.ID) async -> Bool {
        problem = nil
        do {
            do { update(try await source.bring(agent, to: chat)) } catch let gone as ChatProblem where gone.code == "no_agent" {
                // Its ID changes when its computer signs out and in.
                await refreshAgents()
                guard let now = agents.first(where: { $0.name == agent.name && $0.device == agent.device }) else { throw ChatProblem(code: gone.code, message: "\(agent.name) is no longer one of your agents.") }
                update(try await source.bring(now, to: chat))
            }
            await refreshAgents(); return true
        } catch { problem = ChatProblem.of(error).message; return false }
    }

    /// Whom @ and some letters could mean. Nothing is left to finish once the whole name of someone here is there.
    func mentions(_ typed: String, in chat: Chat, most: Int, adding: Bool = true) -> [Mention] {
        func isMeant(_ m: Member) -> Bool { typed.isEmpty || m.name.lowercased().hasPrefix(typed.lowercased()) }
        let here = chat.mentionable.filter(isMeant)
        if here.contains(where: { $0.name.caseInsensitiveCompare(typed) == .orderedSame }) { return [] }
        let others = adding && chat.isActive ? missing(from: chat).filter { m in m.kind == .agent && isMeant(m) && cannotAdd(m, to: chat) == nil } : []
        return Array((here.map { Mention(member: $0) } + others.map { Mention(member: $0, adds: true) }).prefix(most))
    }
    /// Why an agent can't be in a chat, in the few words there is room for. Nil when it can.
    func cannotAdd(_ m: Member, to chat: Chat, with picked: [Member.ID] = []) -> String? {
        guard chat.listed != true, (group(of: chat)?.members ?? chat.members).isStranded(m, picked, beside: chat.members) else { return nil }
        return Self.only(with: m)
    }
    static func only(with m: Member) -> String { "Only with \(m.owner ?? "its person")" }
    /// Puts an agent you name in the chat. What you send meanwhile waits for it, so that it is there to be woken.
    func add(named m: Member, in thread: Message.ID?) {
        guard let chat = selection else { return }
        let before = adds
        adds = Task { await before?.value; if !(await add([m], sharingEverything: false, to: chat)) { problemThread = thread } }
    }
}
