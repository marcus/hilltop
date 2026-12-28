import HilltopMeet
import SwiftUI

/// `--writing`: what formatting looks like while it's written and after it's sent.
@MainActor func writing(to out: URL) async throws {
    let source = Sample.source(), store = await store(source)
    guard var chat = store.selected, let talk = store.messages[chat.id], let finch = talk.first(where: { $0.from?.name == "Finch" }), let robin = talk.first(where: { $0.from?.name == "Robin" }) else { return }

    let smallest = NSSize(width: 760, height: 520)
    let drafts = [
        "words": "The kart **slides wide** on the *last* corner, so ~~0.6~~ `drift_grip` goes to [0.7](https://example.org/plan)",
        "lists": "Before Friday:\n1. Raise the grip\n2. Widen the corner\n  - only the outside edge, so the racing line stays where everyone has learned it\n  - keep the skid marks\n3. Play it ten times",
        "quote": "> Can we fix that before Friday’s build?\n> It slides on the last corner.\nYes, with this:\n```\nkart = {\n    \"drift_grip\": 0.7,\n}\n```\nThen we play it.",
        "empty": "",
    ]
    for (name, draft) in drafts {
        store.keep.drafts[chat.id] = draft.isEmpty ? nil : draft
        store.showsInfo = false
        try await shoot(MainWindow(store: store), "writing-" + name, to: out)
        // Beside Chat Info, the composer is as narrow as it is in a thread.
        store.showsInfo = true
        try await shoot(MainWindow(store: store), "writing-" + name + "-300", to: out, size: NSSize(width: 264 + 300 + 344, height: 680))
        try await shoot(MainWindow(store: store), "writing-" + name + "-narrowest", to: out, size: smallest)
    }
    try await everything(to: out, smallest)

    let said = """
    ## What changed
    I raised `drift_grip` and replayed the corner, following [the plan](https://example.org/plan). See also https://example.org/laps and [example.com](https://example.org/elsewhere).
    > Can we fix that before Friday’s build?
    > It slides on the last corner.
    
    ```python
    # Grip on the last corner
    kart = {
        "top_speed": 28,
        "drift_grip": 0.7,  # was 0.55
    }
    def lap(kart, corner=None):
        return corner or kart["top_speed"] * 1.5
    ```
    | Idea | Clean laps | What it needs |
    |:--|--:|:--|
    | Slow the kart down | 91% | Nothing |
    | **Raise the grip** | 94% | New skid marks |
    | Widen the corner | 97% | `track.blend` and ~~Monday~~ Tuesday |
    """
    let wide = "| Lap | Entry speed | Exit speed | Grip | Slide | Clean |\n|--|--:|--:|--:|--:|--|\n| 1 | 24.1 | 22.8 | 0.70 | 0.4 m | Yes |\n| 2 | 24.6 | 22.9 | 0.70 | 0.6 m | Yes, though it touched the outside kerb on the way out |"
    chat.last = nil
    func saying(_ message: Message, _ text: String) -> Message { var m = message; m.text = text; return m }
    let room = await HilltopProofs.store(SampleSource(name: "Sam", chats: [chat], messages: [chat.id: [saying(robin, "How did it go?"), saying(finch, said)]]))
    try await shoot(MainWindow(store: room), "message-formatted", to: out, size: NSSize(width: 980, height: 860))
    let laps = await HilltopProofs.store(SampleSource(name: "Sam", chats: [chat], messages: [chat.id: [saying(robin, wide), saying(finch, "> Can we fix that?\n\nWe can.\n```\nlet a = 1\n```")]]))
    laps.showsInfo = true
    try await shoot(MainWindow(store: laps), "message-formatted-300", to: out, size: NSSize(width: 908, height: 680))
}

/// Files waiting and agents that answer by themselves, with Chat Info or a thread open, in the sizes that leave the least room.
@MainActor private func everything(to out: URL, _ smallest: NSSize) async throws {
    let art = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-proof-writing-\(ProcessInfo.processInfo.processIdentifier)")
    try FileManager.default.createDirectory(at: art, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: art) }
    let corner = try Drawings.track("corner.png", 1600, 1000, in: art), night = try Drawings.track("night.png", 900, 1200, in: art, grass: 0x2F5A55, road: 0x3A434E, bend: 0.6, radius: 0.3)
    let notes = art.appendingPathComponent("drift notes.txt")
    try Data("Raise the grip to 0.7\n".utf8).write(to: notes)

    let s = await store(Sample.source())
    s.setPaused("kart", false)
    try await Task.sleep(for: .milliseconds(100))
    await s.load()
    for thread in [nil, "k1"] { s.attach([.file(corner.url), .file(night.url), .file(notes)], in: thread) }
    await s.attached()
    let drafts = ["busy-empty": nil, "busy": "The corner **from above**:\n- wider on the outside\n- `drift_grip` at 0.7", "busy-long": (1...14).map { "\($0). Lap \($0) slides **wide**" }.joined(separator: "\n"),
                  "busy-code": "Try `drift_grip` first:\n```\nkart = {\n    \"drift_grip\": 0.7,\n}\n```"] as [String: String?]
    for (name, draft) in drafts {
        for place in ["kart", "kart/k1"] { s.keep.drafts[place] = draft }
        s.closeThread(); s.showsInfo = false
        try await shoot(MainWindow(store: s), "writing-" + name, to: out)
        try await shoot(MainWindow(store: s), "writing-" + name + "-smallest", to: out, size: smallest)
        s.showsInfo = true
        try await shoot(MainWindow(store: s), "writing-" + name + "-smallest-info", to: out, size: smallest)
        s.reply(to: "k1")
        try await shoot(MainWindow(store: s), "writing-" + name + "-smallest-thread", to: out, size: smallest)
        try await shoot(MainWindow(store: s), "writing-" + name + "-thread", to: out)
    }
}
