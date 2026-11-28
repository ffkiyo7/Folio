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
        /// What Folio itself just saved came back from disk: nothing changed.
        case ownWrite
        /// With 自动刷新 off: the file changed on disk and waits for ⌘R (or the editor's 合并).
        case changedUnread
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
    /// How the text was stored (encoding, BOM, line breaks), so saving writes it back the same way.
    @ObservationIgnored private(set) var format = TextFormat.plain
    /// The hash of what the editor last wrote: the watcher's echo of that save is not a change from outside.
    @ObservationIgnored var ownWrite: String?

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

    /// Folio itself just wrote `buffer` (a comment from the page): it is the text now, and the watcher's echo of
    /// it is no change.
    func adopt(_ buffer: String, hash: String) {
        text = format.lineEnding == .lf ? buffer : buffer.replacingOccurrences(of: "\n", with: format.lineEnding.rawValue)
        ownWrite = hash
        if content == .empty && !buffer.isEmpty { content = .text }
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
        guard Prefs.autoReload else {
            if let ownWrite { checkOwnWrite(ownWrite) } else { onChange?(.changedUnread) }
            return
        }
        reloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.load(external: true) }
        }
        reloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    /// With 自动刷新 off, a change right after a save is looked at anyway: it is most likely the save itself.
    private func checkOwnWrite(_ hash: String) {
        let url = url
        Task {
            let loaded = await Task.detached(priority: .userInitiated) { TextLoader.load(url, forceText: false) }.value
            if case .text(let t) = loaded, textHash(t.text) == hash {
                ownWrite = nil
                text = t.text
                format = TextFormat(t)
                byteCount = t.data.count
                onChange?(.ownWrite)
            } else {
                onChange?(.changedUnread)
            }
        }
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
            format = TextFormat(loaded)
            tail = Data(loaded.data.suffix(TextLoader.tailSize))
            if loaded.text == text && content == .text {
                ownWrite = nil
                return
            }
            if let ownWrite, content == .text, textHash(loaded.text) == ownWrite {
                self.ownWrite = nil
                text = loaded.text
                onChange?(.ownWrite)
                return
            }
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
