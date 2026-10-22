import AppKit
import WebKit

/// Swift side of the renderer: sends text to Web/renderer.js and receives outline, links and copy requests.
final class WebBridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    struct ContextInfo {
        var href: String?
        var rawHref: String?
        var text = ""
    }

    let view: ReaderWebView
    private let proxy: ScriptMessageProxy
    weak var model: ReaderModel?

    private var isReady: Bool
    private var pending: [(String, [String: Any])] = []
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
            guard let self, let model = self.model else { return }
            WebContextMenu.rebuild(menu, context: self.context, model: model)
        }
    }

    // MARK: Calls into the page

    func render(_ payload: [String: Any]) {
        // Only the latest render matters; earlier ones still waiting are dropped.
        pending.removeAll { $0.0 == "Folio.render(p)" || $0.0 == "Folio.append(p)" }
        call("Folio.render(p)", ["p": payload])
    }

    func append(_ text: String) { call("Folio.append(p)", ["p": text]) }
    func scrollToHeading(_ id: String, smooth: Bool = false) {
        call("Folio.scrollToHeading(p.id, p.smooth)", ["p": ["id": id, "smooth": smooth]])
    }
    func setStale(_ stale: Bool) { call("Folio.setStale(p)", ["p": stale]) }
    func setAccent(_ hex: String) { call("Folio.setAccent(p)", ["p": hex]) }
    func setStyle(_ style: [String: Any]) { call("Folio.setStyle(p)", ["p": style]) }

    func pick(_ index: Int) { call("Folio.pick(p)", ["p": index]) }
    func clearSearch() { call("Folio.clearSearch()", [:]) }
    func reveal(line: Int, query: String) { call("Folio.reveal(p)", ["p": ["line": line, "query": query]]) }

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

    func evaluate(_ expression: String) async -> Any? {
        guard isReady else { return nil }
        return try? await view.callAsyncJavaScript("return \(expression)", contentWorld: .page)
    }

    private func call(_ body: String, _ args: [String: Any]) {
        guard isReady else {
            pending.append((body, args))
            return
        }
        view.callAsyncJavaScript(body, arguments: args, in: nil, in: .page) { result in
            #if DEBUG
            if case .failure(let error) = result { print("Folio JS error:", body, error) }
            #endif
        }
    }

    // MARK: Messages from the page

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            isReady = true
            let queued = pending
            pending = []
            for (js, args) in queued { call(js, args) }
        case "outline":
            let items = (body["items"] as? [[String: Any]] ?? []).compactMap { item -> OutlineItem? in
                guard let id = item["id"] as? String, let text = item["text"] as? String else { return nil }
                return OutlineItem(id: id, level: item["level"] as? Int ?? 2, text: text)
            }
            model?.outline = items
            if items.isEmpty { model?.currentHeading = nil }
        case "heading":
            model?.currentHeading = body["id"] as? String
        case "anchor":
            if let line = body["line"] as? Int {
                model?.anchorChanged(ReaderModel.Anchor(line: line, delta: body["delta"] as? Double ?? 0))
            }
        case "link":
            if let href = body["href"] as? String {
                model?.followLink(href, newWindow: body["newWindow"] as? Bool ?? false)
            }
        case "copy":
            if let text = body["text"] as? String {
                Pasteboard.copy(text)
                model?.showCopied("已拷贝代码")
            }
        case "error":
            #if DEBUG
            print("Folio page error:", body["message"] ?? "", body["where"] ?? "")
            #endif
        case "context":
            context = ContextInfo(href: body["href"] as? String, rawHref: body["rawHref"] as? String, text: body["text"] as? String ?? "")
        default:
            break
        }
    }

    // MARK: Navigation: the page never navigates; links are handled by the model.

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if let url = action.request.url, url.standardizedFileURL == WebViewPool.indexURL.standardizedFileURL {
            return .allow
        }
        if action.navigationType == .linkActivated, let url = action.request.url {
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
        model?.rerender()
    }
}

struct OutlineItem: Identifiable, Equatable {
    let id: String
    let level: Int
    let text: String
}
