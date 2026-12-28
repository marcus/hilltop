import Foundation

/// The page behind a link, as whoever sent it saw it. It came with the message, so showing it asks nobody.
public struct LinkPreview: Codable, Equatable, Sendable {
    public struct Picture: Codable, Equatable, Sendable {
        public var id: Attachment.ID, width: Int, height: Int
        /// Of one that hasn't been sent.
        public var path: String?
        public init(id: Attachment.ID, width: Int, height: Int, path: String? = nil) { self.id = id; self.width = width; self.height = height; self.path = path }
        var ratio: CGFloat { CGFloat(max(width, 1)) / CGFloat(max(height, 1)) }
        /// Fetched and kept like any other picture.
        var file: Attachment { Attachment(id: id, name: "", size: 0, picture: true, width: width, height: height) }
    }
    public var url: String
    /// Where the link really goes, whatever the page calls itself.
    public var host: String?
    public var title: String?
    public var text: String?
    public var picture: Picture?
    /// A file to play, and a page that plays one for a site whose videos need its own. Either asks the site, so only when someone presses play.
    public var video: String?
    public var player: String?
    public init(url: String, host: String? = nil, title: String? = nil, text: String? = nil, picture: Picture? = nil, video: String? = nil, player: String? = nil) {
        self.url = url; self.host = host; self.title = title; self.text = text; self.picture = picture; self.video = video; self.player = player
    }

    /// Only an ordinary web address, like any link.
    var page: URL? { Self.web(url) }
    enum Playable: Equatable { case file(URL), page(URL) }
    var plays: Playable? { Self.web(player).map(Playable.page) ?? Self.web(video).map(Playable.file) }
    private static func web(_ s: String?) -> URL? { s.flatMap(URL.init(string:)).flatMap { ["http", "https"].contains($0.scheme?.lowercased()) && Links.opens($0) ? $0 : nil } }

    var spoken: String { [plays == nil ? "Link" : "Video", title ?? "", host ?? ""].filter { !$0.isEmpty }.joined(separator: ", ") }
    var printable: LinkPreview {
        var p = self
        p.host = host?.printable(); p.title = title?.printable(); p.text = text?.printable()
        return p
    }
    /// The words still have its link, which may be written without its beginning.
    func isIn(_ words: String?) -> Bool { words.map { $0.contains(url) || url.hasPrefix("https://www.") && $0.contains(url.dropFirst(8)) } ?? false }
}

/// The video playing in a message, in the chat or in a thread. One at a time.
struct Playing: Equatable { let message: Message.ID; var thread: Message.ID? }

extension ChatStore {
    /// All that will be said, with the addresses that another app shared.
    private func words(in place: String) -> String { ([keep.drafts[place] ?? ""] + sharedLinks).joined(separator: "\n") }
    /// What goes with the message being written, unless it was taken off.
    func preview(in place: String) -> LinkPreview? {
        previews[place].flatMap { $0.isIn(words(in: place)) && keep.noPreview[place] != $0.url ? $0 : nil }
    }
    func takeOffPreview(in place: String) { keep.noPreview[place] = previews[place]?.url }
    /// The link whose preview was taken off is still there.
    func goesWithoutPreview(in place: String) -> Bool { keep.noPreview[place].map { LinkPreview(url: $0).isIn(words(in: place)) } ?? false }

    /// The command asks the site, and remembers what it said, so asking again costs nothing. While someone types, the last word may be half an address.
    func lookForPreview(in place: String, typing: Bool) async {
        let words = words(in: place)
        guard words.contains("://") || words.localizedCaseInsensitiveContains("www.") else { previews[place] = nil; keep.noPreview[place] = nil; return }
        if keep.noPreview[place] != nil, !goesWithoutPreview(in: place) { keep.noPreview[place] = nil }
        guard let found = try? await source.preview(words, typing: typing) else { return }
        if let picture = found.picture, files.images[picture.id] == nil, let path = picture.path, let image = await FileShelf.read(path) { files.replace(image, as: picture.id) }
        if !Task.isCancelled, found.isIn(self.words(in: place)) { previews[place] = found }
    }
}
