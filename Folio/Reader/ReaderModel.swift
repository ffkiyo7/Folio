import AppKit
import Observation
import SwiftUI
import WebKit

/// One reading window: a folder, the file open in it, and what the reader shows.
@Observable
final class ReaderModel {
    enum Content: Equatable {
        case loading
        case text
        case empty
        case binary
        case failed(String)
        /// A folder window whose folder has nothing to open.
        case noFile
    }

    /// A reading position: the first visible source line and how far its top is from the window's top.
    struct Anchor: Equatable {
        var line: Int
        var delta: Double
    }

    /// The line under the title: the path, or for a few seconds a short status in its place.
    enum Notice: Equatable { case path, updated, copied }

    private(set) var fileURL: URL?
    private(set) var folder: FolderModel?
    private(set) var kind: FileKind = .text
    private(set) var content: Content = .loading
    /// The file was moved or deleted; the last content stays visible, dimmed.
    private(set) var gone = false
    private(set) var encodingLabel: String?
    private(set) var byteCount = 0
    private(set) var notice: Notice = .path
    private(set) var copiedLabel = "已拷贝路径"
    private(set) var showSource = false
    /// Where the reader is in the open file, as last reported by the page.
    @ObservationIgnored private(set) var anchor: Anchor?
    /// Applied by the first render of the file, for session restore.
    @ObservationIgnored var restoreAnchor: Anchor?
    var outline: [OutlineItem] = []
    var currentHeading: String?
    var columnVisibility: NavigationSplitViewVisibility = .all
    /// Set while a file or folder is dragged over the window.
    var dropTarget: URL?
    var isDropTargeted = false
    let search = DocumentSearch()
    /// ⌘P panel, while shown.
    var quickOpen: QuickOpen?
    /// ⇧⌘F, while it replaces the sidebar.
    var folderSearch: FolderSearch?

    @ObservationIgnored let web = WebBridge()
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var watcher: FileWatcher?
    @ObservationIgnored private var lastData: Data?
    @ObservationIgnored private var lastText = ""
    @ObservationIgnored private var forceText = false
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var reloadWork: DispatchWorkItem?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var pendingFragment: String?
    @ObservationIgnored private var pendingReveal: (line: Int, query: String)?
    @ObservationIgnored private var styleObserver: NSObjectProtocol?
    @ObservationIgnored private var lastStyle = NSDictionary(dictionary: Prefs.webStyle)

    init(url: URL) {
        web.model = self
        search.bridge = web
        styleObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.styleChanged() }
        }
        if url.isDirectory {
            openFolder(url)
        } else {
            open(url)
        }
    }

    // MARK: Derived

    var title: String { fileURL?.lastPathComponent ?? folder?.name ?? "Folio" }

    var sidebarVisible: Bool { columnVisibility != .detailOnly }

    var subtitle: String {
        [subtitlePlace, subtitleExtras].compactMap { $0 }.joined(separator: " · ")
    }

    /// The folder, `~/…` style; the title bar truncates it in the middle.
    var subtitlePlace: String {
        (fileURL?.deletingLastPathComponent() ?? folder?.url)?.abbreviatedPath ?? ""
    }

    /// Language, size or encoding after the path; always shown in full.
    var subtitleExtras: String? {
        var extras: [String] = []
        switch kind {
        case .code(_, let label) where !(showSource && kind.isMarkdown): extras.append(label)
        case .log: extras.append(ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file))
        default: break
        }
        if let encodingLabel { extras.append(encodingLabel) }
        return extras.isEmpty ? nil : extras.joined(separator: " · ")
    }

    // MARK: Opening

    func openFolder(_ url: URL) {
        setFolder(url)
        if let newest = folder?.newestFile {
            open(newest.url)
        } else {
            fileURL = nil
            content = .noFile
            window?.title = title
            Recents.noteOpened(folder: url)
        }
    }

    /// Opens a file in this window.
    func open(_ url: URL, fragment: String? = nil, reveal: (line: Int, query: String)? = nil) {
        let url = url.standardizedFileURL
        if url == fileURL {
            if let fragment { web.scrollToHeading(fragment) }
            if let reveal {
                if content == .text { web.reveal(line: reveal.line, query: reveal.query) } else { pendingReveal = reveal }
            }
            return
        }
        fileURL = url
        anchor = nil
        kind = FileKind(url: url)
        showSource = false
        forceText = false
        gone = false
        lastData = nil
        lastText = ""
        outline = []
        currentHeading = nil
        encodingLabel = nil
        content = .loading
        pendingFragment = fragment
        pendingReveal = reveal
        setFolder(url.deletingLastPathComponent())
        window?.title = title
        window?.representedURL = url
        Recents.noteOpened(file: url)
        Session.scheduleSave()
        startWatching()
        load(external: false)
    }

    private func setFolder(_ url: URL) {
        let url = url.standardizedFileURL
        guard folder?.url != url else { return }
        let model = FolderModel(url: url)
        model.onChange = { [weak self] in self?.folderChanged() }
        folder = model
    }

    private func folderChanged() {
        if content == .noFile, let newest = folder?.newestFile {
            open(newest.url)
        } else if gone, let fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
            // The file came back (moved back, or recreated after a delete).
            startWatching()
            load(external: true)
        }
    }

    // MARK: Loading

    private func startWatching() {
        guard let fileURL else { return }
        let watcher = FileWatcher(url: fileURL) { [weak self] event in
            switch event {
            case .changed: self?.scheduleReload()
            case .gone: self?.markGone()
            }
        }
        watcher.start()
        self.watcher = watcher
    }

    private func scheduleReload() {
        // With automatic refresh off, the change waits for ⌘R.
        guard Prefs.autoReload else { return }
        reloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.load(external: true) }
        }
        reloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    private func markGone() {
        guard !gone else { return }
        gone = true
        web.setStale(true)
    }

    private func load(external: Bool) {
        guard let url = fileURL else { return }
        loadGeneration += 1
        let generation = loadGeneration
        let force = forceText
        Task {
            let result = await Task.detached(priority: .userInitiated) { TextLoader.load(url, forceText: force) }.value
            guard generation == self.loadGeneration, url == self.fileURL else { return }
            self.apply(result, external: external)
        }
    }

    private func apply(_ result: LoadResult, external: Bool) {
        switch result {
        case .text(let loaded):
            let wasGone = gone
            gone = false
            if wasGone { web.setStale(false) }
            if loaded.data == lastData && content == .text { return }
            encodingLabel = loaded.encodingLabel
            byteCount = loaded.data.count
            if external, content == .text, kind == .log, let old = lastData,
               loaded.data.count > old.count, loaded.data.starts(with: old),
               let delta = String(data: loaded.data.suffix(from: old.count), encoding: loaded.encoding) {
                web.append(delta)
                search.refresh()
            } else {
                let old = lastText
                lastText = loaded.text
                render(preserve: content == .text, previous: external && content == .text ? old : nil)
            }
            lastText = loaded.text
            lastData = loaded.data
            content = .text
            if external && Prefs.reloadNotice { showNotice(.updated, for: 3.5) }
        case .empty:
            lastData = Data()
            lastText = ""
            byteCount = 0
            outline = []
            gone = false
            content = .empty
        case .binary:
            outline = []
            content = .binary
        case .missing:
            if content == .loading { content = .failed("找不到这个文件。") } else { markGone() }
        case .failed(let message):
            content = .failed(message)
        }
    }

    /// `previous` is the text before a change on disk, for the "after reload" setting.
    private func render(preserve: Bool, previous: String? = nil) {
        var payload: [String: Any] = [
            "text": lastText,
            "preserve": preserve,
            "accent": Prefs.documentAccentHex,
            "stale": gone,
            "style": Prefs.webStyle
        ]
        if let previous {
            switch Prefs.afterReload {
            case .keep: break
            case .jump: if let line = Self.firstChangedLine(previous, lastText) { payload["jump"] = line }
            case .end: payload["toEnd"] = true
            }
        }
        if let base = fileURL?.deletingLastPathComponent() { payload["base"] = base.absoluteString }
        if let pendingFragment { payload["fragment"] = pendingFragment }
        pendingFragment = nil
        if let restoreAnchor, !preserve { payload["restore"] = ["line": restoreAnchor.line, "delta": restoreAnchor.delta] }
        restoreAnchor = nil
        if let pendingReveal { payload["reveal"] = ["line": pendingReveal.line, "query": pendingReveal.query] }
        pendingReveal = nil
        switch kind {
        case .markdown where showSource:
            payload["kind"] = "code"
            payload["lang"] = "markdown"
        case .markdown:
            payload["kind"] = "markdown"
        case .code(let language, _):
            payload["kind"] = "code"
            if let language { payload["lang"] = language }
        case .log:
            payload["kind"] = "log"
        case .text:
            payload["kind"] = "text"
        }
        web.render(payload)
        search.refresh()
    }

    /// The first source line that differs between two versions of the file.
    nonisolated static func firstChangedLine(_ old: String, _ new: String) -> Int? {
        let a = old.split(separator: "\n", omittingEmptySubsequences: false)
        let b = new.split(separator: "\n", omittingEmptySubsequences: false)
        for i in 0..<min(a.count, b.count) where a[i] != b[i] { return i }
        if a.count == b.count { return nil }
        // Lines only added (or removed) at the end: the first new line, or the new last line.
        return b.count > a.count ? a.count : max(0, b.count - 1)
    }

    /// ⌘R, and the only way to see a change while automatic refresh is off.
    func reload() {
        guard fileURL != nil else { return }
        load(external: true)
    }

    func anchorChanged(_ anchor: Anchor) {
        self.anchor = anchor
        Session.scheduleSave()
    }

    private func styleChanged() {
        let style = NSDictionary(dictionary: Prefs.webStyle)
        guard style != lastStyle else { return }
        lastStyle = style
        web.setStyle(Prefs.webStyle)
    }

    /// After the web content process restarts.
    func rerender() {
        if content == .text { render(preserve: false) }
    }

    func openAsTextAnyway() {
        forceText = true
        if case .code = kind {} else { kind = .text }
        load(external: false)
    }

    // MARK: Notices

    func showCopied(_ label: String) {
        copiedLabel = label
        showNotice(.copied, for: 1.8)
    }

    private func showNotice(_ notice: Notice, for seconds: Double) {
        noticeTask?.cancel()
        self.notice = notice
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.notice = .path
        }
    }

    // MARK: Actions

    func copyPath() {
        guard let fileURL else { return }
        Pasteboard.copy(fileURL.path)
        showCopied("已拷贝路径")
    }

    func copyFileName() {
        guard let fileURL else { return }
        Pasteboard.copy(fileURL.lastPathComponent)
        showCopied("已拷贝文件名")
    }

    func copyFolderPath() {
        guard let url = fileURL?.deletingLastPathComponent() ?? folder?.url else { return }
        Pasteboard.copy(url.path)
        showCopied("已拷贝文件夹路径")
    }

    func copySelectionAsMarkdown() {
        Task {
            guard let text = await web.evaluate("Folio.selectionMarkdown()") as? String, !text.isEmpty else { return }
            Pasteboard.copy(text)
        }
    }

    func copyAllAsRichText() {
        Task {
            guard let html = await web.evaluate("Folio.documentHTML()") as? String,
                  let text = await web.evaluate("Folio.documentText()") as? String else { return }
            Pasteboard.copy(html: "<meta charset=\"utf-8\">" + html, plain: text)
            showCopied("已拷贝全文")
        }
    }

    func reveal() {
        guard let url = fileURL ?? folder?.url else { return }
        FileManagerApp.current.reveal(url)
    }

    func openInEditor() {
        guard let fileURL else { return }
        ExternalEditor.open(fileURL)
    }

    func toggleSource() {
        guard kind.isMarkdown, content == .text else { return }
        showSource.toggle()
        render(preserve: true)
    }

    func toggleSidebar() {
        withAnimation { columnVisibility = sidebarVisible ? .detailOnly : .all }
    }

    // MARK: Finding

    func showQuickOpen() {
        quickOpen = quickOpen == nil ? QuickOpen(folder: folder) : nil
    }

    func pickQuickOpen(_ row: QuickOpen.Row) {
        quickOpen = nil
        open(row.url, fragment: row.headingIndex.map { ":h\($0)" })
    }

    func toggleFolderSearch() {
        if let folderSearch {
            // A second ⇧⌘F while the field is not focused brings focus back instead of closing.
            folderSearch.focus()
            return
        }
        guard let folder else { return }
        folderSearch = FolderSearch(folder: folder)
        if !sidebarVisible { withAnimation { columnVisibility = .all } }
    }

    func closeFolderSearch() {
        folderSearch = nil
    }

    func pickFolderHit(_ url: URL, _ hit: FolderSearch.Hit) {
        guard let query = folderSearch?.query, !query.isEmpty else { return }
        folderSearch?.current = (url, hit.line)
        open(url, reveal: (hit.line, query))
    }

    func scrollTo(heading id: String) {
        web.scrollToHeading(id)
        currentHeading = id
    }

    /// Window opacity below 100 %: the window stops painting its own background, so the blurred desktop
    /// behind it shows through one translucent surface under both the sidebar and the page.
    func setTranslucent(_ on: Bool) {
        window?.isOpaque = !on
        window?.backgroundColor = on ? .clear : .windowBackgroundColor
        web.view.underPageBackgroundColor = on ? .clear : Palette.documentBackground
    }

    func updateDocumentAccent() {
        web.setAccent(Prefs.documentAccentHex)
    }

    /// Links in the document: local text files open in Folio, folders in the file manager, the rest elsewhere.
    func followLink(_ href: String, newWindow: Bool) {
        guard let url = URL(string: href) else { return }
        guard url.isFileURL else {
            NSWorkspace.shared.open(url)
            return
        }
        let fragment = url.fragment.flatMap { $0.isEmpty ? nil : $0.removingPercentEncoding ?? $0 }
        let target = URL(fileURLWithPath: url.path).standardizedFileURL
        guard FileManager.default.fileExists(atPath: target.path) else {
            NSSound.beep()
            return
        }
        if target.isDirectory {
            FileManagerApp.current.open(folder: target)
        } else if !FileKind.isOpenable(target) {
            NSWorkspace.shared.open(target)
        } else if newWindow || Prefs.linkTarget == .newWindow {
            WindowManager.shared.openInNewWindow(target)
        } else {
            open(target, fragment: fragment)
        }
    }

    /// Dropped on the window: folders open in a new window, the first file opens here.
    func handleDrop(_ urls: [URL]) {
        var openedHere = false
        for url in urls {
            if url.isDirectory {
                WindowManager.shared.openInNewWindow(url)
            } else if !openedHere {
                open(url)
                openedHere = true
            } else {
                WindowManager.shared.openInNewWindow(url)
            }
        }
    }
}
