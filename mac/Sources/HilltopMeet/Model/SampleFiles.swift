import Foundation

/// Chats with made-up pictures and files, for renders.
extension Sample {
    public struct Drawing: Sendable {
        public var name: String, url: URL, width: Int, height: Int
        public init(name: String, url: URL, width: Int, height: Int) { self.name = name; self.url = url; self.width = width; self.height = height }
    }

    private static func clock(_ minute: Int) -> Date { now.addingTimeInterval(Double(minute - 50) * 60) }
    private static func said(_ n: Int64, _ from: String, _ minute: Int, _ text: String = "", _ files: [Attachment], pending: Bool = false, failed: String? = nil, in thread: Message.ID? = nil) -> Message {
        let m = room.first { $0.name == from }!
        return Message(id: "p\(n)", chat: "kart", pos: pending || failed != nil ? nil : n, at: clock(minute).milliseconds, kind: "message",
                       from: Author(seat: m.seat, agent: m.agent, name: m.name, label: m.label, icon: m.icon, mine: m.mine), text: text,
                       thread: thread, inChat: thread == nil, pending: pending ? true : nil, failed: failed, files: files.isEmpty ? nil : files, summary: Message.summary(files))
    }
    private static func file(_ id: String, _ name: String, _ size: Int64, gone: Bool = false) -> Attachment { Attachment(id: id, name: name, size: size, gone: gone ? true : nil) }
    private static func straight(_ id: String, _ name: String, _ size: Int64, here: Bool = false) -> Attachment { var f = file(id, name, size); f.straight = true; f.path = here ? "/sample/\(name)" : nil; return f }
    private static func picture(_ id: String, _ d: Drawing, size: Int64 = 482_113) -> Attachment {
        Attachment(id: id, name: d.name, type: "image/png", size: size, picture: true, width: d.width, height: d.height)
    }
    private static func source(_ talk: [Message], _ drawings: [String: Drawing], stalled: [String] = []) -> SampleSource {
        var chat = kart
        chat.last = talk.last; chat.head = Int64(talk.count); chat.lastAt = talk.last?.at ?? chat.lastAt
        for i in chat.members.indices { chat.members[i].readTo = chat.head }
        return SampleSource(name: "Sam", chats: [chat] + others, messages: Dictionary(uniqueKeysWithValues: [("kart", talk)] + others.map { ($0.id, [$0.last!]) }), files: drawings.mapValues(\.url), stalled: stalled)
    }

    /// Pictures and files as they usually come.
    public static func sharing(corner: Drawing, three: [Drawing]) -> SampleSource {
        let shots = three.enumerated().map { picture("s\($0)", $1) }
        return source([
            said(1, "Robin", 38, "The kart slides wide here. Can we fix that before Friday’s build?", [picture("corner", corner)]),
            said(2, "Lee", 44, "Three ways the corner could go. I like the second.", shots),
            said(3, "Juniper", 47, "Lap times for build 48, and the kart with the new wheels.", [file("laps", "laps-build-48.csv", 48_200), file("kart", "kart-wheels.blend", 12_400_000)]),
        ], Dictionary(uniqueKeysWithValues: [("corner", corner)] + zip(shots.map(\.id), three)))
    }

    /// Links with the page behind each: with a picture, without one, with a small one, with a very long title, and a video.
    public static func pages(corner: Drawing, small: Drawing, three: [Drawing]) -> SampleSource {
        func link(_ n: Int64, _ from: String, _ minute: Int, _ words: String, _ page: LinkPreview) -> Message {
            var m = said(n, from, minute, words.isEmpty ? page.url : words + " " + page.url, []); m.preview = page; return m
        }
        func shown(_ id: String, _ d: Drawing) -> LinkPreview.Picture { .init(id: id, width: d.width, height: d.height) }
        let pages = [
            LinkPreview(url: "https://kartclub.example/corners", host: "kartclub.example", title: "Drawing a good corner", text: "Why the widest line is not always the fastest one", picture: shown("page0", corner)),
            LinkPreview(url: "https://notes.example/drift", host: "notes.example", title: "Drift, in one page", text: "Grip, weight and the moment to let go"),
            LinkPreview(url: "https://shop.example/flags/chequered", host: "shop.example", title: "Chequered flag, 30 cm", picture: shown("page1", small)),
            LinkPreview(url: "https://a-very-long-name-for-a-magazine-about-small-vehicles.example/2026/12/whole-track", host: "a-very-long-name-for-a-magazine-about-small-vehicles.example",
                        title: "The complete and unabridged history of the hairpin bend, from the first soapbox races on the hill to the tracks that people draw on their kitchen tables today", text: "Part one of eleven, with maps, letters, and drawings by the people who were there", picture: shown("page2", three[0])),
            LinkPreview(url: "https://film.example/lap", host: "film.example", title: "One lap of the new track", text: "Kart Club", picture: shown("page3", three[1]), video: "https://film.example/lap.mp4"),
        ]
        return source([
            link(1, "Robin", 30, "This is what I meant:", pages[0]), link(2, "Lee", 34, "", pages[1]), link(3, "Juniper", 38, "For the finish line?", pages[2]),
            link(4, "Finch", 42, "Found it.", pages[3]), link(5, "Robin", 47, "Build 48:", pages[4]),
        ], ["page0": corner, "page1": small, "page2": three[0], "page3": three[1]])
    }

    /// Chat Info with both shared pages. The older question was settled last.
    public static func decisions(_ corner: Drawing, members count: Int = 4, whole: Bool = false) -> SampleSource {
        var chat = kart
        chat.title = count == 12 ? "Track Art and Playtesting for the Last Corner by the Lighthouse" : "Track Art"
        chat.members = Array(room.prefix(4))
        let more = ["Avery Montgomery-Rodriguez from the animation and scenery team", "Kit", "Lee", "Marin", "Noor", "Tove", "Polly", "Kai"]
        for n in 4..<count {
            let name = n - 4 < more.count ? more[n - 4] : "Racer \(n)"
            chat.members.append(Member(seat: name, name: name, kind: .person, canRemove: true))
        }
        if count > 6 { chat.members[1].listening = false }
        var group = kartGroup
        group.general = "general"; group.members = chat.members
        if !whole { group.members.append(Member(seat: "Cleo", name: "Cleo", kind: .person)) }
        chat.group = group.id; chat.listed = true
        var general = chat
        general.id = "general"; general.title = "General"; general.members = group.members; general.last = nil; general.head = 0
        var turn = said(1, "Finch", -1460, "Last turn", [])
        turn.question = Question(title: turn.text, closed: .init(by: turn.from!, text: "Keep the **lighthouse**. Lose the tunnel.", at: clock(42).milliseconds))
        var width = said(3, "Wren", -1440, "Track width", [], in: "p2")
        width.question = Question(title: width.text, closed: .init(by: width.from!, text: "Widen the exit by one kart.", at: clock(-1430).milliseconds))
        let talk = [turn, said(2, "Robin", -1450, "How much room do we need for two karts?", []), width,
                    said(4, "Sam", 43, "The new corner is in [the track plan](https://tinykart.example/track).", [picture("corner", corner)]),
                    said(5, "Robin", 47, "Lap times with the wider exit.", [file("laps", "laps.csv", 48200)])]
        chat.last = talk.last; chat.head = 5
        return SampleSource(name: "Sam", chats: [chat, general], messages: [chat.id: talk], groups: [group], files: ["corner": corner.url], now: { now })
    }

    /// Weeks of pictures, files and links, some of them in a thread.
    public static func plenty(_ drawings: [Drawing]) -> SampleSource {
        let people = ["Robin", "Lee", "Finch", "Juniper", "Sam"], names = ["laps-build-48.csv", "kart-wheels.blend", "drift.lua", "Playtest notes from the second week of December.pdf", "engine.wav"]
        var pictures: [String: Drawing] = [:]
        let talk = (1...120).map { i -> Message in
            let from = people[i % people.count], minute = 40 - (120 - i) * 400
            switch i % 6 {
            case 1:
                let some = (0...(i % 3)).map { k in picture("d\(i)-\(k)", drawings[(i / 6 + k) % drawings.count]) }
                for (k, p) in some.enumerated() { pictures[p.id] = drawings[(i / 6 + k) % drawings.count] }
                return said(Int64(i), from, minute, "The corner on lap \(i).", some, in: i % 4 == 3 ? "p\(i - 1)" : nil)
            case 3: return said(Int64(i), from, minute, "", [file("f\(i)", names[i / 6 % names.count], 48_200)])
            case 5: return said(Int64(i), from, minute, linksTalk[i / 6 % linksTalk.count].1, [])
            default: return said(Int64(i), from, minute, "Lap \(i) was clean.", [])
            }
        }
        return source(talk, pictures)
    }

    /// The same in a thread, and one that couldn't be sent.
    public static func sharingInAThread(corner: Drawing, three: [Drawing]) -> SampleSource {
        let shots = three.enumerated().map { picture("s\($0)", $1) }
        return source([
            said(1, "Robin", 38, "The kart slides wide here. Can we fix that before Friday’s build?", [picture("corner", corner)]),
            said(2, "Lee", 44, "Three ways the corner could go. I like the second.", shots, in: "p1"),
            said(3, "Juniper", 45, "Build 48 is ready to play.", []),
            said(4, "Juniper", 47, "", [file("laps", "laps-build-48.csv", 48_200)], in: "p1"),
            said(5, "Sam", 49, "This is the old one.", [picture("mine", corner)], failed: "There’s no room for more files right now. Try again in a day or two.", in: "p1"),
            said(6, "Sam", 49, "I’ll try it tonight.", [], failed: "This chat has reached the server’s storage ceiling.", in: "p3"),
        ], Dictionary(uniqueKeysWithValues: [("corner", corner), ("mine", corner)] + zip(shots.map(\.id), three)))
    }

    /// One of every shape, and more than anyone should send at once.
    public static func shapes(wide: Drawing, tall: Drawing, small: Drawing, white: Drawing, many: [Drawing]) -> SampleSource {
        let crowd = (0..<8).map { (picture("m\($0)", many[$0 % many.count]), many[$0 % many.count]) }
        return source([
            said(1, "Lee", 40, "", crowd.map(\.0)),
            said(2, "Robin", 42, "", [picture("wide", wide)]),
            said(3, "Sam", 43, "", [picture("white", white), picture("tall", tall)]),
            said(4, "Finch", 45, "The new flag, at its real size.", [picture("small", small, size: 900)]),
            said(5, "Robin", 46, "", [file("long", "Tiny Kart track design and playtesting notes from the second week of December.pdf", 2_310_000)]),
        ], Dictionary(uniqueKeysWithValues: crowd.map { ($0.0.id, $0.1) } + [("wide", wide), ("tall", tall), ("small", small), ("white", white)]))
    }
    public static func tall(_ d: Drawing) -> SampleSource { source([said(1, "Lee", 43, "The whole menu on a phone.", [picture("tall", d)])], ["tall": d]) }

    /// On the way, too large to come by itself, run out, damaged, and not sent.
    public static func troubles(corner: Drawing, other: Drawing, damaged: Drawing) -> SampleSource {
        source([
            said(1, "Robin", 38, "", [picture("stuck", corner), picture("large", other, size: 24_600_000)]),
            said(2, "Lee", 41, "", [picture("expired", other), picture("damaged", damaged)]),
            said(3, "Juniper", 42, "", [file("old", "laps-build-31.csv", 48_200, gone: true), file("stuckfile", "kart-wheels.blend", 12_400_000)]),
            said(6, "Lee", 43, "", [straight("scan", "windmill-scan.ply", 1_240_000_000), straight("away", "whole-track.mov", 6_800_000_000)]),
            said(7, "Sam", 44, "", [straight("ours", "kart-turntable.mov", 412_000_000, here: true)]),
            said(4, "Sam", 45, "Here’s the new corner.", [picture("mine", corner)], failed: "There’s no room for more files right now. Try again in a day or two."),
            said(5, "Sam", 46, "", [file("going", "skid-marks.zip", 64_000_000)], pending: true),
        ], ["mine": corner, "damaged": damaged], stalled: ["stuck", "stuckfile"])
    }
}

extension ChatStore {
    /// For renders: what a click would open.
    public func viewPicture(_ n: Int) { let all = gallery; if all.indices.contains(n) { view(all[n].file, of: all[n].message) } }
    public func openRow(_ id: Attachment.ID) {
        for m in messages.values.joined() { if let f = m.files?.first(where: { $0.id == id }) { Task { await files.open(f, of: m) } } }
    }
    /// Waits for everything on its way to the message box.
    public func attached() async { for task in files.copying.values { await task.value } }
}
