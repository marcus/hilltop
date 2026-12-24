import SwiftUI

/// One for each block of code, for the keyboard, VoiceOver and a long press.
struct CopyCode: View {
    let text: String
    var body: some View {
        let codes = Array(MessageBlock.codes(in: text).prefix(9))
        ForEach(codes.indices, id: \.self) { i in
            let title = codes.count == 1 ? "Copy Code" : "Copy Code \(i + 1)"
            #if os(macOS)
            Button(title) { Clipboard.copy(codes[i]) }
            #else
            Button(title, systemImage: "curlybraces") { Clipboard.copy(codes[i]) }
            #endif
        }
    }
}

/// Where each link in a message goes, in full, to read and to copy.
struct CopyLinks: View {
    let text: String
    var body: some View {
        let links = Array(NamedLink.all(in: text).prefix(20))
        #if os(macOS)
        // One that stands alone shows its address under the pointer.
        if links.count > 1 { Menu("Copy Link") { ForEach(links) { link in Button(link.address) { Clipboard.copy(link.address) } } } } else { ForEach(links) { link in Button("Copy Link") { Clipboard.copy(link.address) } } }
        #else
        if links.count > 3 { Menu("Copy Link", systemImage: "link") { rows(links) } } else { rows(links) }
        #endif
    }
    #if os(iOS)
    private func rows(_ links: [NamedLink]) -> some View {
        ForEach(links) { link in
            Button { Clipboard.copy(link.address) } label: { Text("Copy Link"); Text(link.address); Image(systemName: "link") }
        }
    }
    #endif
}

/// A message is one thing to VoiceOver, so its links are among its actions.
struct OpenLinks: View {
    @Environment(\.openURL) private var openURL
    let text: String
    var body: some View {
        ForEach(NamedLink.all(in: text).prefix(9)) { link in Button("Open \(link.words)") { openURL(link.url) } }
    }
}
