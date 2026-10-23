import Foundation
import Observation

/// The file open in a window: what kind it is, what loading it gave, and whether it is still there. Loads off the
/// main thread, watches the file, and reports each change; ReaderModel decides how it is shown.
@Observable
final class DocumentState {
    enum Content: Equatable {
        case loading
        case text
        case empty
        case binary
        case failed(String)
        /// A folder window whose folder has nothing to open (ReaderModel's, never a document's).
        case noFile
    }

    /// What a load changed.
    enum Change {
        /// New text. `previous` is the text before a change on disk while text was showing (for "刷新后");
        /// `preserve` means text was showing, so the reading position stays.
        case text(previous: String?, preserve: Bool, external: Bool)
        /// Text added at the end of a log that is showing (tail -f).
        case appended(String)
        /// The file went away (true) or came back (false); the last text stays.
        case stale(Bool)
        /// Empty, binary or unreadable: nothing for the page to show.
        case cleared
    }

    let url: URL
    private(set) var kind: FileKind
    private(set) var content: Content = .loading
    /// The file was moved or deleted; the last content stays visible, dimmed.
    private(set) var gone = false
    /// Shown after the path when the file is not UTF-8.
    private(set) var encodingLabel: String?
    private(set) var byteCount = 0
    /// When the file was last written, as of the last load.
    private(set) var modified: Date?
    /// The text last read.
    @ObservationIgnored private(set) var text = ""

    @ObservationIgnored var onChange: ((Change) -> Void)?
    @ObservationIgnored private var encoding: String.Encoding = .utf8
    /// The last bytes read, to tell a file that only grew from one that was rewritten.
    @ObservationIgnored private var tail = Data()
    @ObservationIgnored private var forceText = false
    @ObservationIgnored private var watcher: FileWatcher?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var reloadWork: DispatchWorkItem?

    init(url: URL) {
        self.url = url
        kind = FileKind(url: url)
    }

    func start() {
        startWatching()
        load(external: false)
    }

    /// The window moved on to another file: nothing from this one arrives any more.
    func close() {
        onChange = nil
        watcher?.stop()
        watcher = nil
        reloadWork?.cancel()
        generation += 1
    }

    /// ⌘R, and the only way to see a change while automatic refresh is off.
    func reload() {
        load(external: true)
    }

    func openAsTextAnyway() {
        forceText = true
        if case .code = kind {} else { kind = .text }
        load(external: false)
    }

    /// Something in the folder changed: a file that was gone may be back (moved back, or recreated after a delete).
    func folderChanged() {
        guard gone, FileManager.default.fileExists(atPath: url.path) else { return }
        startWatching()
        load(external: true)
    }

    // MARK: Loading

    private func startWatching() {
        let watcher = FileWatcher(url: url) { [weak self] event in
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
        onChange?(.stale(true))
    }

    private nonisolated enum Loaded: Sendable {
        case whole(LoadResult)
        case appended(AppendedText)
    }

    private func load(external: Bool) {
        generation += 1
        let generation = generation
        let url = url
        let force = forceText
        // A log that is showing and only grew: read just the new bytes instead of the whole file.
        let grown = external && kind == .log && content == .text && !gone
            ? (known: byteCount, tail: tail, encoding: encoding) : nil
        Task {
            let loaded = await Task.detached(priority: .userInitiated) { () -> Loaded in
                if let grown, let added = TextLoader.appended(to: url, known: grown.known, tail: grown.tail, encoding: grown.encoding) {
                    return .appended(added)
                }
                return .whole(TextLoader.load(url, forceText: force))
            }.value
            guard generation == self.generation else { return }
            switch loaded {
            case .whole(let result): self.apply(result, external: external)
            case .appended(let added): self.apply(added)
            }
        }
    }

    private func apply(_ added: AppendedText) {
        byteCount = added.byteCount
        tail = added.tail
        text += added.text
        onChange?(.appended(added.text))
    }

    private func apply(_ result: LoadResult, external: Bool) {
        switch result {
        case .text(let loaded):
            if gone {
                gone = false
                onChange?(.stale(false))
            }
            encodingLabel = loaded.encodingLabel
            byteCount = loaded.data.count
            modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            encoding = loaded.encoding
            tail = Data(loaded.data.suffix(TextLoader.tailSize))
            if loaded.text == text && content == .text { return }
            let wasText = content == .text
            let previous = text
            text = loaded.text
            content = .text
            onChange?(.text(previous: external && wasText ? previous : nil, preserve: wasText, external: external))
        case .empty:
            text = ""
            byteCount = 0
            tail = Data()
            gone = false
            content = .empty
            onChange?(.cleared)
        case .binary:
            content = .binary
            onChange?(.cleared)
        case .missing:
            if content == .loading { content = .failed("找不到这个文件。") } else { markGone() }
        case .failed(let message):
            content = .failed(message)
        }
    }
}
