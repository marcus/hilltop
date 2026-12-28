import AVKit
import SwiftUI
import WebKit

/// Plays a video in its message, from the moment it is there until it goes.
struct VideoPlayer: View {
    let plays: LinkPreview.Playable, fails: @MainActor () -> Void
    var body: some View {
        switch plays {
        case .file(let url): FileVideo(url: url, fails: fails).id(url)
        case .page(let url): PageVideo(url: url, fails: fails).id(url)
        }
    }
}

/// A video file, in the system's own player.
@MainActor private struct FileVideo {
    let url: URL, fails: @MainActor () -> Void

    @MainActor final class Keeper {
        let player: AVPlayer
        private var watch: NSKeyValueObservation?
        init(_ url: URL, _ fails: @escaping @MainActor () -> Void) {
            // Nothing a site left here on another day goes along.
            player = AVPlayer(playerItem: AVPlayerItem(asset: AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: []])))
            watch = player.currentItem?.observe(\.status) { item, _ in if item.status == .failed { Task { @MainActor in fails() } } }
            #if os(iOS)
            // Someone pressed play, so it is heard, whatever the switch on the side says.
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            #endif
            player.play()
        }
        func stop() {
            watch = nil; player.pause(); player.replaceCurrentItem(with: nil)
            #if os(iOS)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
            #endif
        }
    }
    func makeCoordinator() -> Keeper { Keeper(url, fails) }
}
#if os(macOS)
extension FileVideo: NSViewRepresentable {
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = context.coordinator.player; view.showsFullScreenToggleButton = true
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {}
    static func dismantleNSView(_ view: AVPlayerView, coordinator: Keeper) { coordinator.stop(); view.player = nil }
}
#else
extension FileVideo: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controls = AVPlayerViewController()
        controls.player = context.coordinator.player
        return controls
    }
    func updateUIViewController(_ controls: AVPlayerViewController, context: Context) {}
    static func dismantleUIViewController(_ controls: AVPlayerViewController, coordinator: Keeper) { coordinator.stop(); controls.player = nil }
}
#endif

#if os(macOS)
private typealias Represents = NSViewRepresentable
#else
private typealias Represents = UIViewRepresentable
#endif

/// The player of a site whose videos need its own. It starts with nothing of anyone's, and leaves nothing here.
private struct PageVideo: Represents {
    @Environment(\.openURL) private var openURL
    let url: URL, fails: @MainActor () -> Void

    @MainActor final class Keeper: NSObject, WKNavigationDelegate, WKUIDelegate {
        let fails: @MainActor () -> Void, open: (URL) -> Void
        init(fails: @escaping @MainActor () -> Void, open: @escaping (URL) -> Void) { self.fails = fails; self.open = open }

        func webView(_ view: WKWebView, didFailProvisionalNavigation: WKNavigation!, withError error: Error) { if (error as NSError).code != NSURLErrorCancelled { fails() } }
        /// Its title or its logo leads to the site, which opens in the browser like any link.
        func webView(_ view: WKWebView, createWebViewWith: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let to = action.request.url, Links.opens(to) { open(to) }
            return nil
        }
        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.targetFrame?.isMainFrame == true, action.navigationType == .linkActivated, let to = action.request.url else { return .allow }
            if Links.opens(to) { open(to) }
            return .cancel
        }
    }
    func makeCoordinator() -> Keeper { Keeper(fails: fails) { [openURL] in openURL($0) } }

    @MainActor private func made(_ keeper: Keeper) -> WKWebView {
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        setup.mediaTypesRequiringUserActionForPlayback = []
        setup.preferences.isElementFullscreenEnabled = true
        #if os(iOS)
        setup.allowsInlineMediaPlayback = true
        #endif
        let view = WKWebView(frame: .zero, configuration: setup)
        view.navigationDelegate = keeper; view.uiDelegate = keeper
        view.underPageBackgroundColor = .black
        #if os(iOS)
        view.isOpaque = false; view.backgroundColor = .black; view.scrollView.isScrollEnabled = false; view.scrollView.contentInsetAdjustmentBehavior = .never
        #endif
        view.loadHTMLString(Self.page(url), baseURL: Self.home)
        return view
    }
    /// YouTube plays only on a page that says where it is. This is the address of the app, and the same for everyone.
    static let home = URL(string: "https://hilltop.opentangle.com")!
    static func page(_ url: URL) -> String {
        let address = url.absoluteString.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "%22")
        return """
        <!doctype html><meta name="viewport" content="width=device-width"><meta name="referrer" content="origin">
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}iframe{border:0;width:100%;height:100%;display:block}</style>
        <iframe src="\(address)" allow="autoplay; fullscreen; encrypted-media; picture-in-picture" allowfullscreen></iframe>
        """
    }
    @MainActor private static func stop(_ view: WKWebView) { view.stopLoading(); view.navigationDelegate = nil; view.uiDelegate = nil; view.loadHTMLString("", baseURL: nil) }
    #if os(macOS)
    func makeNSView(context: Context) -> WKWebView { made(context.coordinator) }
    func updateNSView(_ view: WKWebView, context: Context) {}
    static func dismantleNSView(_ view: WKWebView, coordinator: Keeper) { stop(view) }
    #else
    func makeUIView(context: Context) -> WKWebView { made(context.coordinator) }
    func updateUIView(_ view: WKWebView, context: Context) {}
    static func dismantleUIView(_ view: WKWebView, coordinator: Keeper) { stop(view) }
    #endif
}
