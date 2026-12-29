import Foundation
import Messages
import WebKit

/// Shared state between the Messages controller and the SwiftUI views.
@MainActor
final class AppModel: NSObject, ObservableObject {
    enum Screen { case home, playing, scores }

    @Published var presentationStyle: MSMessagesAppPresentationStyle = .compact
    @Published var screen: Screen = .home
    @Published var isLoading = false

    /// The game in the bubble that was tapped, if any.
    @Published var game: GameState?
    /// This device's id in the current chat, and how many people are in it (including you).
    @Published var deviceID = ""
    @Published var chatSize = 2

    /// The score MapTap shared or copied at the end of the game, waiting to be sent.
    @Published var captured: ShareParser.Result?

    @Published var name: String = UserDefaults.standard.string(forKey: "mtc.name") ?? "" {
        didSet { UserDefaults.standard.set(name, forKey: "mtc.name") }
    }

    #if DEBUG
    /// Debug only: act as a second person in the chat, so one simulator can play both sides.
    @Published var debugFriend = false {
        didSet { if let game { showGame(game) } }
    }
    static let debugFriendID = "00000000-0000-0000-0000-00000000F00D"
    static let debugFriendName = "Sam"
    #endif

    var requestStyle: (MSMessagesAppPresentationStyle) -> Void = { _ in }
    var sendScore: (ShareParser.Result) -> Void = { _ in }
    var openExternally: (URL) -> Void = { _ in }

    var localID: String {
        #if DEBUG
        if debugFriend { return Self.debugFriendID }
        #endif
        return deviceID
    }

    var hasPlayedThisGame: Bool { game?.hasPlayed(localID) ?? false }
    var displayName: String {
        #if DEBUG
        if debugFriend { return Self.debugFriendName }
        #endif
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Player" : String(trimmed.prefix(20))
    }

    /// One web view for the whole session, so a game survives switching between compact and expanded.
    lazy var webView: WKWebView = makeWebView()
    private var loadingObservation: NSKeyValueObservation?
    private var offsetObservation: NSKeyValueObservation?

    func showGame(_ state: GameState?) {
        game = state
        captured = nil
        screen = hasPlayedThisGame ? .scores : .home
    }

    func play() {
        screen = .playing
        if webView.url == nil { webView.load(URLRequest(url: MapTapLink.home)) }
        requestStyle(.expanded)
    }

    func close() {
        screen = hasPlayedThisGame ? .scores : .home
        requestStyle(.compact)
    }

    func send(_ result: ShareParser.Result) {
        captured = nil
        sendScore(result)
    }

    fileprivate func received(sharedText: String) {
        if let result = ShareParser.parse(sharedText) { captured = result }
    }

    #if DEBUG
    /// Debug only: pretend MapTap's Share button was tapped, by copying a sample result through the
    /// page's own clipboard API. This goes through the same hook as a real share.
    func debugFakeShare() {
        let rounds = (0..<5).map { _ in Int.random(in: 20...100) }
        let emoji = ["🎉", "👍", "😐", "🔥", "😬"]
        let row = zip(rounds, emoji).map { "\($0)\($1)" }.joined(separator: " ")
        let total = rounds.reduce(0, +) * 2
        let text = "www.maptap.gg \(GameState.todayKey())\n\(row)\nFinal score: \(total)"
        let js = "navigator.clipboard.writeText(\(Self.jsString(text))).catch(function(){})"
        screen = .playing
        if webView.url == nil { webView.load(URLRequest(url: MapTapLink.home)) }
        webView.evaluateJavaScript(js) { [weak self] _, error in
            // Page not ready yet (or clipboard refused): feed the text straight to the parser.
            if error != nil { Task { @MainActor in self?.received(sharedText: text) } }
        }
        requestStyle(.expanded)
    }

    private static func jsString(_ s: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [s])
        let array = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return "\(array)[0]"
    }
    #endif

    private func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        // Catch MapTap's own Share / Copy result so we can read the score without scraping the page.
        config.userContentController.addUserScript(WKUserScript(source: Self.shareHookScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.add(WeakScriptHandler(self), name: "shared")

        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = true
        view.navigationDelegate = self
        view.uiDelegate = self
        // Messages collapses the expanded app when you drag down while its scroll view is at the very top.
        // Keeping the page 1pt below the top softens this for the globe, though a fast downward flick can
        // still collapse the sheet (see docs/DECISIONS.md); "Back to the map" restores the game.
        view.scrollView.bounces = false
        view.scrollView.contentInset.bottom = 1
        offsetObservation = view.scrollView.observe(\.contentOffset, options: [.new]) { scrollView, _ in
            let minY = -scrollView.adjustedContentInset.top + 1
            if scrollView.contentOffset.y < minY {
                Task { @MainActor in scrollView.contentOffset.y = minY }
            }
        }
        view.isOpaque = false
        view.backgroundColor = UIColor(red: 0.06, green: 0.13, blue: 0.20, alpha: 1)
        #if DEBUG
        if #available(iOS 16.4, *) { view.isInspectable = true }
        #endif
        loadingObservation = view.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
            let loading = view.isLoading
            Task { @MainActor in self?.isLoading = loading }
        }
        return view
    }

    private static let shareHookScript = """
    (function () {
      if (window.__mtcHooked) return; window.__mtcHooked = true;
      function report(t) { try { if (t) window.webkit.messageHandlers.shared.postMessage(String(t)); } catch (e) {} }
      try {
        if (navigator.clipboard && navigator.clipboard.writeText) {
          var write = navigator.clipboard.writeText.bind(navigator.clipboard);
          navigator.clipboard.writeText = function (t) { report(t); return write(t); };
        }
      } catch (e) {}
      try {
        if (navigator.share) {
          var share = navigator.share.bind(navigator);
          navigator.share = function (d) {
            var t = [d && d.title, d && d.text, d && d.url].filter(Boolean).join('\\n');
            // A daily result goes straight to the chat, so skip the system share sheet for it.
            // Daily results have a date before "Final score" (as ShareParser requires); others share normally.
            if (/(January|February|March|April|May|June|July|August|September|October|November|December)\\s+\\d{1,2}\\b[\\s\\S]*Final score:\\s*\\d+/i.test(t)) { report(t); return Promise.resolve(); }
            return share(d);
          };
        }
      } catch (e) {}
      document.addEventListener('copy', function () {
        setTimeout(function () { report(String(window.getSelection())); }, 0);
      }, true);
    })();
    """
}

extension AppModel: WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let text = message.body as? String else { return }
        received(sharedText: text)
    }
}

extension AppModel: WKNavigationDelegate, WKUIDelegate {
    // Keep maptap.gg inside the chat; open everything else in Safari.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        if let url = action.request.url, action.targetFrame?.isMainFrame ?? true,
           let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
           !MapTapLink.isMapTap(url), action.navigationType == .linkActivated {
            openExternally(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // Links with target="_blank": load MapTap pages here, others in Safari.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if MapTapLink.isMapTap(url) { webView.load(URLRequest(url: url)) } else { openExternally(url) }
        }
        return nil
    }
}

/// Avoids the retain cycle WKUserContentController would create with the model.
@MainActor
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
