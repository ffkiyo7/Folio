import WebKit

/// Whoever owns a web view now: gets the page's messages, decoded.
protocol PageMessageHandler: AnyObject {
    func received(_ message: PageMessage)
}

/// Decodes script messages and forwards them to whoever owns the web view now. WKUserContentController retains
/// its handlers, so the owner is held weakly here.
final class ScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: PageMessageHandler?
    /// The page posts "ready" once; a pre-warmed view may get it before it has an owner.
    private(set) var isReady = false

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let decoded = PageMessage(body: message.body) else {
            #if DEBUG
            print("Folio: unknown page message", message.body)
            #endif
            return
        }
        if decoded == .ready { isReady = true }
        target?.received(decoded)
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

/// The reader's web view. Dropped files go to the window (which opens them) instead of the page, the context menu is
/// rebuilt by the bridge, and a click makes its pane the window's current one.
final class ReaderWebView: WKWebView {
    var menuBuilder: ((NSMenu, NSEvent) -> Void)?
    var onActivate: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onActivate?()
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        onActivate?()
        super.rightMouseDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onActivate?() }
        return became
    }

    // MARK: Drops
    // AppKit hands a drag over the page to the web view even when it isn't registered for it, and WebKit keeps it,
    // so the window never sees it. In WebKit's place, files go to the window's handlers (ReaderWindow); nothing
    // else is taken.

    override func registerForDraggedTypes(_ newTypes: [NSPasteboard.PasteboardType]) {
        super.registerForDraggedTypes([.fileURL])
    }

    private var readerWindow: ReaderWindow? { window as? ReaderWindow }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        readerWindow?.draggingEntered(sender) ?? []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        readerWindow?.draggingUpdated(sender) ?? []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        readerWindow?.draggingExited(sender)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        readerWindow?.draggingEnded(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        readerWindow?.performDragOperation(sender) ?? false
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {}

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        menuBuilder?(menu, event)
    }
}
