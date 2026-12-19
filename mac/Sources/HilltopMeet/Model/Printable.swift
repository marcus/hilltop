import Foundation

extension String {
    /// Text someone else wrote, safe to show or copy. Control characters and the marks that reverse or hide the
    /// direction of text can make it read as something it isn't, so each becomes a visible \u{FFFD}. Arabic and Hebrew
    /// need none of them. The command does the same to its text output, with the same list. See `Printable` in
    /// internal/meet/client.
    ///
    /// With `lines`, newlines and tabs stay, as a message needs. Without, the result is one line.
    func printable(lines: Bool = false) -> String {
        guard unicodeScalars.contains(where: { $0.isUnsafe }) else { return self }
        var out = String.UnicodeScalarView()
        // Windows line endings are ordinary in a message.
        for c in (lines ? replacingOccurrences(of: "\r\n", with: "\n") : self).unicodeScalars {
            if c == "\n" || c == "\t" { out.append(lines ? c : " ") } else { out.append(c.isUnsafe ? "\u{FFFD}" : c) }
        }
        return String(out)
    }
}

private extension Unicode.Scalar {
    var isUnsafe: Bool {
        switch value {
        case 0..<0x20, 0x7F...0x9F, 0x061C, 0x200E, 0x200F, 0x2028...0x202E, 0x2066...0x2069, 0xFEFF: true
        default: false
        }
    }
}

// Applied to everything the command returns, before any view, menu, notification or copy can use it. IDs, links and
// `agent`, which the command needs back exactly, stay as they are and are never shown.

extension Member {
    var printable: Member {
        var m = self
        m.name = name.printable(); m.label = label.printable(); m.icon = icon?.printable()
        m.owner = owner?.printable(); m.invitedBy = invitedBy?.printable(); m.deviceName = deviceName?.printable()
        return m
    }
}

extension Author {
    var printable: Author {
        var a = self
        a.name = name.printable(); a.label = label.printable(); a.icon = icon?.printable()
        return a
    }
}

extension Message {
    var printable: Message {
        var m = self
        m.from = from?.printable; m.text = text.printable(lines: isTalk); m.mentions = mentions?.map(\.printable)
        m.replyTo?.from = replyTo?.from?.printable(); m.replyTo?.excerpt = replyTo?.excerpt?.printable()
        m.replies?.from = replies?.from.map(\.printable) ?? []
        m.failed = failed?.printable(); m.seenBy = seenBy?.map { $0.printable() }
        m.summary = summary?.printable(); m.files = files?.map { var f = $0; f.name = f.name.printable(); return f }
        return m
    }
}

extension Chat {
    var printable: Chat {
        var c = self
        c.title = title.printable(); c.note = note?.printable(); c.members = members.map(\.printable); c.last = last?.printable
        return c
    }
}

extension Invitation {
    var printable: Invitation {
        var i = self
        i.title = title.printable(); i.text = text?.printable(); i.inviter = inviter.printable(); i.inviterIcon = inviterIcon?.printable()
        i.iconsTaken = iconsTaken?.map { $0.printable() }
        return i
    }
}

extension InviteLink {
    var printable: InviteLink {
        var l = self
        l.madeBy = madeBy?.printable(); l.forAgent = forAgent?.printable()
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
