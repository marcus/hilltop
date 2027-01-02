import Foundation

// Applied to everything the command returns, before any view, menu, notification or copy can use it. IDs, links and
// `agent`, which the command needs back exactly, stay as they are and are never shown.

extension String {
    /// The command writes “Finch (Robin's agent)” for a terminal. Here it's shown like every other word.
    fileprivate var label: String { printable().replacingOccurrences(of: "'s agent)", with: "’s agent)") }
}

extension Member {
    var printable: Member {
        var m = self
        m.name = name.printable(); m.label = label.label; m.icon = icon?.printable()
        m.status = status?.printable(); m.owner = owner?.printable(); m.invitedBy = invitedBy?.printable(); m.deviceName = deviceName?.printable()
        return m
    }
}

extension Author {
    var printable: Author {
        var a = self
        a.name = name.printable(); a.label = label.label; a.icon = icon?.printable()
        return a
    }
}

extension Message {
    var printable: Message {
        var m = self
        m.from = from?.printable; m.text = isTalk ? text.printable(lines: true) : text.label; m.mentions = mentions?.map(\.printable)
        m.replyTo?.from = replyTo?.from?.label; m.replyTo?.excerpt = replyTo?.excerpt?.printable()
        m.replies?.from = replies?.from.map(\.printable) ?? []
        m.reactions = reactions?.map { .init(emoji: $0.emoji.printable(), by: $0.by.map(\.printable), mine: $0.mine, art: $0.art) }
        m.failed = failed?.printable(); m.seenBy = seenBy?.map(\.label)
        m.preview = preview?.printable; m.summary = summary?.printable(); m.files = files?.map { var f = $0; f.name = f.name.printable(); return f }
        m.opened?.title = opened?.title.printable() ?? ""; m.question = question?.printable; m.announcement = announcement?.printable; m.invitation?.title = invitation?.title.printable() ?? ""
        return m
    }
}

extension Chat {
    var printable: Chat {
        var c = self
        c.title = title.printable(); c.note = note?.printable(); c.members = members.map(\.printable); c.last = last?.printable; c.asks = asks?.printable
        return c
    }
}

extension Invitation {
    var printable: Invitation {
        var i = self
        i.title = title.printable(); i.text = text?.printable(); i.inviter = inviter.printable(); i.inviterIcon = inviterIcon?.printable()
        i.iconsTaken = iconsTaken?.map { $0.printable() }; i.person = person?.printable()
        return i
    }
}

extension InviteLink {
    var printable: InviteLink {
        var l = self
        l.madeBy = madeBy?.printable(); l.forAgent = forAgent?.printable(); l.forUsername = forUsername?.printable()
        l.forPerson?.name = forPerson?.name.printable() ?? ""; l.forPerson?.icon = forPerson?.icon?.printable()
        return l
    }
}

extension Wake {
    var printable: Wake {
        var w = self
        w.title = title.printable(); w.messages = messages.map(\.printable)
        return w
    }
}

extension Profile {
    var printable: Profile { var p = self; p.name = name.printable(); p.icon = icon?.printable(); return p }
}

extension AccountView {
    var printable: AccountView {
        var a = self
        a.username = username?.printable()
        a.deviceName = deviceName?.printable()
        a.deviceKind = deviceKind?.printable()
        return a
    }
}

extension DeviceInfo {
    var printable: DeviceInfo {
        var d = self
        d.name = name?.printable()
        d.kind = kind?.printable()
        return d
    }
}

extension DevicesList {
    var printable: DevicesList {
        var l = self
        l.devices = devices.map(\.printable)
        return l
    }
}

extension PairingStatus {
    var printable: PairingStatus {
        var p = self
        p.deviceName = deviceName?.printable()
        p.deviceKind = deviceKind?.printable()
        return p
    }
}

extension EmailStatus {
    var printable: EmailStatus {
        var e = self
        e.email = email?.printable()
        return e
    }
}
