import AppKit
import WebKit

/// Swift side of the renderer: sends text to the page (PageCall) and receives outline, links and copy requests
/// (PageMessage).
final class WebBridge: NSObject, PageMessageHandler, WKNavigationDelegate, WKUIDelegate {
    struct ContextInfo: Equatable {
        var href: String?
        var rawHref: String?
        var text = ""
        var hasCommentTarget = false
    }

    let view: ReaderWebView
    private let proxy: ScriptMessageProxy
    weak var pane: Pane?
    private var model: ReaderModel? { pane?.owner }

    private var isReady: Bool
    private var pending: [PageCall] = []
    private(set) var context = ContextInfo()

    override init() {
        let entry = WebViewPool.shared.take()
        view = entry.view
        proxy = entry.proxy
        isReady = entry.proxy.isReady
        super.init()
        proxy.target = self
        view.navigationDelegate = self
        view.uiDelegate = self
        view.menuBuilder = { [weak self] menu, _ in
            guard let self, let pane = self.pane, let model = self.model else { return }
            pane.activate()
            WebContextMenu.rebuild(menu, context: self.context, model: model)
        }
        view.onActivate = { [weak self] in self?.pane?.activate() }
    }

    // MARK: Calls into the page

    /// Calls made before the page is ready wait for it; of the document changes, only the latest render matters.
    func send(_ call: PageCall) {
        if case .render = call { pending.removeAll(where: \.changesDocument) }
        guard isReady else {
            pending.append(call)
            return
        }
        view.callAsyncJavaScript(call.script, arguments: call.arguments, in: nil, in: .page) { result in
            #if DEBUG
            if case .failure(let error) = result { print("Folio JS error:", call.script, error) }
            #endif
        }
    }

    /// Runs after any render queued before it, so results always describe the current document.
    func search(_ query: String) async -> (Int, [DocumentSearch.Item]) {
        guard isReady,
              let result = try? await view.callAsyncJavaScript("return Folio.search(q)", arguments: ["q": query], contentWorld: .page) as? [String: Any]
        else { return (0, []) }
        let raw = result["items"] as? [[String: Any]] ?? []
        let items = raw.enumerated().map { i, item in
            DocumentSearch.Item(
                id: i,
                section: item["section"] as? String ?? "",
                before: item["before"] as? String ?? "",
                match: item["match"] as? String ?? "",
                after: item["after"] as? String ?? ""
            )
        }
        return (result["count"] as? Int ?? items.count, items)
    }

    /// The selection's Markdown source (its text outside Markdown).
    func selectionMarkdown() async -> String? { await evaluate("Folio.selectionMarkdown()") as? String }
    /// The whole document for 拷贝全文为富文本: HTML with its look inlined (empty outside Markdown), and plain text.
    func documentRich() async -> (html: String, text: String)? {
        guard let r = await evaluate("Folio.documentRich()") as? [String: Any],
              let html = r["html"] as? String, let text = r["text"] as? String else { return nil }
        return (html, text)
    }

    /// Any expression, for the queries above and for tests.
    func evaluate(_ expression: String) async -> Any? {
        guard isReady else { return nil }
        return try? await view.callAsyncJavaScript("return \(expression)", contentWorld: .page)
    }

    // MARK: Messages from the page

    func received(_ message: PageMessage) {
        switch message {
        case .ready:
            isReady = true
            let queued = pending
            pending = []
            for call in queued { send(call) }
        case .outline(let items):
            pane?.outline = items
            if items.isEmpty { pane?.currentHeading = nil }
        case .heading(let id):
            pane?.currentHeading = id
        case .anchor(let anchor):
            pane?.anchorChanged(anchor)
        case .link(let href, let newWindow):
            pane?.activate()
            model?.followLink(href, newWindow: newWindow)
        case .copy(let text):
            Pasteboard.copy(text)
            model?.showCopied("已拷贝代码")
        case .context(let info):
            context = info
        case .scroll(let top):
            if let pane { model?.paneScrolled(pane, to: top) }
        case .metrics(let metrics):
            pane?.scrollMetricsChanged(metrics)
        case .annotate(let draft):
            pane?.activate()
            pane?.annotate(draft)
        case .annotations(let found, let missing):
            pane?.annotationsPlaced(found: found, missing: missing)
        case .annotationClicked(let id):
            if let pane { model?.annotationClicked(id, in: pane) }
        case .annotationLeft(let id):
            model?.annotationLeft(id)
        case .comment(let draft):
            pane?.activate()
            pane?.composeComment(draft)
        case .commentClicked(let id, let rect):
            pane?.activate()
            pane?.comments.show(id, rect: rect)
        case .dismissCommentPopover:
            CommentPopover.close()
            CommentComposer.close()
        case .commentsPlaced(let missing):
            pane?.comments.placed(missing: missing)
        case .copySelection:
            // As ⌘C: the page's copy handler puts rich and plain text on the pasteboard.
            NSApp.sendAction(#selector(NSText.copy(_:)), to: view, from: nil)
            model?.showCopied("已拷贝")
        case .error(let message, let location):
            #if DEBUG
            print("Folio page error:", message, location)
            #endif
        }
    }

    // MARK: Navigation: the page never navigates; links are handled by the model.

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if let url = action.request.url, url.standardizedFileURL == WebViewPool.indexURL.standardizedFileURL {
            return .allow
        }
        if action.navigationType == .linkActivated, let url = action.request.url {
            pane?.activate()
            model?.followLink(url.absoluteString, newWindow: false)
        }
        return .cancel
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { model?.followLink(url.absoluteString, newWindow: true) }
        return nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isReady = false
        webView.loadFileURL(WebViewPool.indexURL, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        pane?.rerender()
    }
}

struct OutlineItem: Identifiable, Equatable, Decodable {
    let id: String
    let level: Int
    let text: String
}
