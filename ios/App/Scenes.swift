#if DEBUG
import Foundation

/// Made-up chats for pictures and checks. `HILLTOP_SCENE` picks one when the app opens.
enum Scenes {
    @MainActor static func store(_ scene: String) -> ChatStore {
        let newcomer = ["welcome", "join", "link"].contains(scene)
        let source: SampleSource
        switch scene {
        case "welcome", "join", "link": source = SampleSource()
        case "long", "long-info": source = long()
        default: source = Sample.source(fresh: scene == "empty")
        }
        let store = ChatStore(source: source)
        store.now = { Sample.now }
        store.restsOnList = true
        store.keep.icon = "bird-3"
        if !newcomer { store.keep.name = "Sam" }
        Task {
            await source.offer(Sample.invitation, link: Sample.link)
            while store.phase == .loading { try? await Task.sleep(for: .milliseconds(20)) }
            switch scene {
            case "join": store.keep.name = "Sam"; await store.open(link: Sample.link)
            case "link": store.joining = .init(link: "")
            case "new": store.beginStarting()
            case "empty": store.show("editor")
            case "chat": store.show("kart")
            case "draft": store.show("kart"); store.keep.drafts["kart"] = "I can draw the skid marks tonight.\nThen we can try it on Friday."
            case "info": store.show("kart"); _ = await store.makeLink(sharingEverything: false); store.showsInfo = true
            case "add": store.show("kart"); try? await Task.sleep(for: .milliseconds(300)); store.adding = .both
            case "left": store.show("kart"); await store.leave()
            case "long": store.show("kart")
            case "long-info": store.show("kart"); store.showsInfo = true
            default: break
            }
        }
        return store
    }

    private static func long() -> SampleSource {
        var chat = Sample.kart
        chat.title = "Tiny Kart track design, playtesting and the Friday build list"
        for name in ["Avery Montgomery-Rodriguez", "Cleo", "Marin", "Noor", "Tove", "Iris"] {
            chat.members.append(Member(seat: name, name: name, kind: .person, invitedBy: "Robin", canRemove: true))
        }
        return SampleSource(name: "Sam", chats: [chat] + Sample.others, messages: ["kart": Sample.kartTalk])
    }
}
#endif
