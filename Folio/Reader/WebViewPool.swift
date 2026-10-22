import WebKit

/// Forwards script messages to whoever owns the web view now. WKUserContentController retains its handlers,
/// so the owner is held weakly here.
final class ScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    /// The page posts "ready" once; a pre-warmed view may get it before it has an owner.
    private(set) var isReady = false

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String: Any], body["type"] as? String == "ready" { isReady = true }
        target?.userContentController(controller, didReceive: message)
    }
}

/// Keeps one web view loaded with the renderer, so a new window only has to hand it the text.
final class WebViewPool {
    static let shared = WebViewPool()

    struct Entry {
        let view: ReaderWebView
        let proxy: ScriptMessageProxy
    }

    private var spare: Entry?

    static let indexURL = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Web")!

    func prewarm() {
        if spare == nil { spare = make() }
    }

    func take() -> Entry {
        let entry = spare ?? make()
        spare = nil
        DispatchQueue.main.async { self.prewarm() }
        return entry
    }

    private func make() -> Entry {
        let proxy = ScriptMessageProxy()
        let config = WKWebViewConfiguration()
        config.userContentController.add(proxy, name: "folio")
        config.suppressesIncrementalRendering = true
        let view = ReaderWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 700), configuration: config)
        view.setValue(false, forKey: "drawsBackground")
        view.underPageBackgroundColor = Palette.documentBackground
        view.allowsMagnification = true
        view.allowsBackForwardNavigationGestures = false
        #if DEBUG
        view.isInspectable = true
        #endif
        // Read access to the whole disk so relative images in a document load.
        view.loadFileURL(Self.indexURL, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        return Entry(view: view, proxy: proxy)
    }
}

/// The reader's web view. Drops pass through to the window (which opens the dropped file) instead of the page,
/// and the context menu is rebuilt by the bridge.
final class ReaderWebView: WKWebView {
    var menuBuilder: ((NSMenu, NSEvent) -> Void)?

    override func registerForDraggedTypes(_ newTypes: [NSPasteboard.PasteboardType]) {}

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        menuBuilder?(menu, event)
    }
}
