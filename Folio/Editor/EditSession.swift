import AppKit
import Observation

/// Editing one file in a pane (docs/editing-spec.md §1–3): the buffer (in SourceEditor), the text it started from
/// on disk (`base`), whether it has unsaved changes, and what happens when the file changes on disk meanwhile:
/// taken over when nothing is unsaved, merged when the changes are on different lines, a conflict otherwise.
/// Saving never writes over a version it hasn't seen.
@Observable
final class EditSession {
    /// Shown above the editor while it is set.
    enum Banner: Equatable {
        /// Both the buffer and the disk changed the same lines.
        case conflict
        /// With 自动刷新 off: the file changed on disk and hasn't been looked at.
        case diskChanged
        /// Saving failed; the buffer is kept.
        case failed(String)
        /// A buffer left unsaved last time (the app quit or crashed).
        case draft
    }

    let url: URL
    let editor: SourceEditor
    let format: TextFormat
    private(set) var isDirty = false
    private(set) var banner: Banner?
    /// The disk and the buffer side by side, from a banner's 查看差异.
    private(set) var showingDiff = false
    /// The text on disk while there is a conflict or an unread change.
    @ObservationIgnored private(set) var diskText: String?
    /// The last text read from or written to disk; what the buffer's changes are measured against.
    @ObservationIgnored private(set) var baseText: String
    @ObservationIgnored private(set) var baseHash: String
    @ObservationIgnored private(set) var draft: Drafts.Draft?
    /// What the change marks compare with: the file at git HEAD, or as it was opened.
    @ObservationIgnored private var reference: String
    /// The buffer before the last change from disk was taken in: what an agent's lines are put back to.
    @ObservationIgnored private var beforeAgent: String?
    @ObservationIgnored private var marksWork: DispatchWorkItem?
    @ObservationIgnored private var marksGeneration = 0
    @ObservationIgnored private var draftTimer: Timer?
    @ObservationIgnored private var draftWritten: String?
    @ObservationIgnored private var autosaveWork: DispatchWorkItem?

    /// Unsaved changes came or went.
    @ObservationIgnored var onDirtyChange: (() -> Void)?
    /// Saved (true) or the buffer took a change from disk (false), for the path line's notice.
    @ObservationIgnored var onNotice: ((ReaderModel.Notice) -> Void)?
    /// The buffer changed, for the outline.
    @ObservationIgnored var onTextChange: (() -> Void)?
    /// Asks the pane to save (autosave), so a file that is gone gets its prompt.
    @ObservationIgnored var requestSave: (() -> Void)?

    /// `text` is the file's text in the buffer form ("\n" line breaks).
    init(url: URL, text: String, format: TextFormat, markdown: Bool, root: URL?) {
        self.url = url
        self.format = format
        baseText = text
        baseHash = textHash(text)
        reference = text
        editor = SourceEditor(text: text, markdown: markdown, fontSize: Prefs.fontSize, folder: url.deletingLastPathComponent(), root: root)
        editor.showsLineNumbers = Prefs.editorLineNumbers
        editor.onChange = { [weak self] in self?.textChanged() }
        if let saved = Drafts.shared.load(url.path), saved.text != text {
            draft = saved
            banner = .draft
        }
        editor.onChangeBar = { [weak self] line, rect in self?.peek(line: line, rect: rect) }
        loadReference()
    }

    /// A change bar was clicked: what the lines were, from before the agent's change for its lines, else from the
    /// version the marks compare with.
    private func peek(line: Int, rect: NSRect) {
        let fromAgent = editor.agentLines.contains(line) && beforeAgent != nil
        let old = fromAgent ? beforeAgent! : reference
        guard let change = RevertChange.change(from: old, to: editor.text, at: line) else { return }
        ChangePeek.show(fromAgent ? "磁盘上的改动之前" : "改动之前", old: change.old, relativeTo: rect, of: editor.textView) { [weak self] in
            guard let self else { return }
            self.editor.apply(RevertChange.edit(change, in: self.editor.text), actionName: "撤回这一处")
        }
    }

    var text: String { editor.text }
    var name: String { url.lastPathComponent }

    // MARK: Changes

    private func textChanged() {
        let dirty = editor.text != baseText
        if dirty != isDirty {
            isDirty = dirty
            onDirtyChange?()
        }
        // While the draft banner waits for 恢复 or 丢弃, the draft on disk is the only copy of last time's changes:
        // nothing but those two buttons touches it.
        if isDirty { startDrafts() } else { stopDrafts(remove: banner != .draft) }
        scheduleMarks()
        onTextChange?()
        if isDirty && Prefs.editorAutosave {
            autosaveWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.requestSave?() }
            autosaveWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
        }
    }

    /// The marks beside the line numbers follow the buffer a moment after typing stops.
    private func scheduleMarks() {
        marksWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.updateMarks() }
        marksWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func updateMarks() {
        marksGeneration += 1
        let generation = marksGeneration
        let old = reference, new = editor.text
        Task {
            let marks = await Task.detached(priority: .userInitiated) { Self.marks(from: old, to: new) }.value
            guard generation == marksGeneration else { return }
            editor.changeMarks = marks
        }
    }

    /// Which buffer lines differ from `old`: added, changed, or with lines removed after them.
    nonisolated static func marks(from old: String, to new: String) -> [Int: ChangeMark] {
        var marks: [Int: ChangeMark] = [:]
        guard old != new else { return marks }
        var deleted = 0, inserted: [Int] = []
        var lastNew = -1
        func flush() {
            if deleted > 0 && inserted.isEmpty {
                marks[max(0, lastNew)] = marks[max(0, lastNew)] ?? .removedBelow
            }
            for (k, j) in inserted.enumerated() { marks[j] = k < deleted ? .modified : .added }
            deleted = 0
            inserted = []
        }
        for op in LineDiff.ops(Merge3.lines(old), Merge3.lines(new)) {
            switch op {
            case .same(_, let j):
                flush()
                lastNew = j
            case .delete: deleted += 1
            case .insert(let j): inserted.append(j)
            }
        }
        flush()
        return marks
    }

    private func loadReference() {
        let url = url
        Task {
            let head = await Task.detached(priority: .utility) { GitHistory.headContent(for: url) }.value
            if let head { reference = TextFormat.normalize(head) }
            updateMarks()
        }
    }

    // MARK: Saving

    enum SaveResult: Equatable { case saved, notSaved }

    /// ⌘S. Doesn't write while a conflict waits, or when the file changed on disk since it was read (that change
    /// is merged in first, and the buffer stays unsaved).
    @discardableResult
    func save(force: Bool = false) -> SaveResult {
        autosaveWork?.cancel()
        if banner == .conflict && !force { return .notSaved }
        let text = editor.text
        do {
            switch try SafeWriter.save(text, format: format, to: url, baseHash: force ? nil : baseHash) {
            case .saved(let hash):
                saved(text, hash: hash)
                return .saved
            case .changedOnDisk(let disk):
                diskChanged(disk)
                return isDirty ? .notSaved : .saved
            }
        } catch {
            banner = .failed(error.message)
            return .notSaved
        }
    }

    /// 存储到…: the buffer written somewhere else, as the file's encoding.
    func write(to target: URL) -> Bool {
        guard let data = format.encode(editor.text) else {
            banner = .failed("有些字符无法用 \(format.encodingName) 编码保存。")
            return false
        }
        do {
            try data.write(to: target, options: .atomic)
            return true
        } catch {
            banner = .failed(error.localizedDescription)
            return false
        }
    }

    /// The hash of the text just written, so the watcher's echo of it isn't taken for a change.
    @ObservationIgnored var onWrote: ((String) -> Void)?

    private func saved(_ text: String, hash: String) {
        onWrote?(hash)
        baseText = text
        baseHash = hash
        diskText = nil
        if case .failed = banner { banner = nil }
        if banner == .conflict { banner = nil }
        editor.agentLines = []
        stopDrafts(remove: banner != .draft)
        if isDirty {
            isDirty = false
            onDirtyChange?()
        }
        onNotice?(.saved)
        LocalSnapshots.shared.note(url, text: text)
    }

    // MARK: Changes on disk

    /// The file on disk now reads `disk` (buffer form). Rules of docs/editing-spec.md §3.2.
    func diskChanged(_ disk: String) {
        guard disk != baseText else {
            if banner == .diskChanged { banner = nil }
            return
        }
        let ours = editor.text
        if ours == baseText {
            take(disk, theirs: Self.changedLines(from: ours, to: disk), notice: .updated)
            return
        }
        if ours == disk {
            // Both sides wrote the same thing.
            setBase(disk)
            banner = nil
            return
        }
        switch Merge3.merge(base: baseText, ours: ours, theirs: disk) {
        case .merged(let merged, let theirs):
            take(merged, base: disk, theirs: theirs, notice: .merged)
        case .conflict:
            diskText = disk
            banner = .conflict
        }
    }

    /// With 自动刷新 off the change waits for 合并.
    func diskChangedUnread() {
        if banner == nil || banner == .diskChanged { banner = .diskChanged }
    }

    private func take(_ text: String, base: String? = nil, theirs: [Range<Int>], notice: ReaderModel.Notice) {
        if !theirs.isEmpty { beforeAgent = editor.text }
        setBase(base ?? text)
        diskText = nil
        if banner == .conflict || banner == .diskChanged { banner = nil }
        showingDiff = false
        editor.replaceAll(with: text, actionName: "外部改动")
        editor.forgetPaths()
        editor.flash(lines: theirs)
        textChanged()
        onNotice?(notice)
    }

    private func setBase(_ text: String) {
        baseText = text
        baseHash = textHash(text)
    }

    /// The lines of `new` that differ from `old`, as runs.
    nonisolated static func changedLines(from old: String, to new: String) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        for op in LineDiff.ops(Merge3.lines(old), Merge3.lines(new)) {
            guard case .insert(let j) = op else { continue }
            if let last = runs.last, last.upperBound == j { runs[runs.count - 1] = last.lowerBound..<(j + 1) } else { runs.append(j..<(j + 1)) }
        }
        return runs
    }

    // MARK: Banners

    /// 用磁盘版本: the buffer becomes the disk's text; it is kept in the drafts folder first, and ⌘Z brings it back.
    func useDisk() {
        guard let disk = diskText else { return }
        Drafts.shared.keep(editor.text, for: url.path)
        take(disk, theirs: [], notice: .updated)
    }

    /// 保留我的: the disk's version becomes the base, so the next ⌘S writes the buffer over it. That version is kept
    /// as a snapshot first, even for a file in git.
    func keepMine() {
        guard let disk = diskText else { return }
        LocalSnapshots.shared.note(url, text: disk, force: true)
        setBase(disk)
        diskText = nil
        banner = nil
        showingDiff = false
        textChanged()
    }

    /// 合并 on the "磁盘上的文件已更新" banner.
    func mergeUnread(_ disk: String) {
        banner = nil
        diskChanged(disk)
    }

    func setShowingDiff(_ on: Bool) {
        showingDiff = on
    }

    func dismissFailure() {
        if case .failed = banner { banner = nil }
    }

    /// 恢复 on the draft banner: the buffer takes the draft, unsaved. When the file changed on disk since the
    /// draft's version, the draft is merged with it the way a change on disk is (§3.2): a conflict when both
    /// changed the same lines, or when the draft's version isn't known.
    func restoreDraft() {
        guard let draft else { return }
        self.draft = nil
        banner = nil
        showingDiff = false
        let disk = baseText
        guard draft.baseHash != baseHash else {
            editor.replaceAll(with: draft.text, actionName: "恢复改动")
            textChanged()
            return
        }
        if let base = draft.base, case .merged(let merged, let theirs) = Merge3.merge(base: base, ours: draft.text, theirs: disk) {
            editor.replaceAll(with: merged, actionName: "恢复改动")
            editor.flash(lines: theirs)
            textChanged()
            onNotice?(.merged)
            return
        }
        editor.replaceAll(with: draft.text, actionName: "恢复改动")
        diskText = disk
        banner = .conflict
        textChanged()
    }

    func dropDraft() {
        draft = nil
        if banner == .draft { banner = nil }
        showingDiff = false
        Drafts.shared.remove(url.path)
    }

    /// The other side of 查看差异: the disk's text, or the draft's.
    var diffOther: String? {
        banner == .draft ? draft?.text : diskText
    }

    // MARK: Drafts

    private func startDrafts() {
        guard draftTimer == nil else { return }
        draftTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.writeDraft() }
        }
    }

    private func writeDraft() {
        let text = editor.text
        guard isDirty, banner != .draft, text != draftWritten else { return }
        draftWritten = text
        Drafts.shared.save(Drafts.Draft(path: url.path, text: text, baseHash: baseHash, base: baseText, saved: .now))
    }

    private func stopDrafts(remove: Bool) {
        draftTimer?.invalidate()
        draftTimer = nil
        draftWritten = nil
        if remove { Drafts.shared.remove(url.path) }
    }

    /// The changes are dropped (不存储): nothing of them is kept.
    func discard() {
        stopDrafts(remove: banner != .draft)
        autosaveWork?.cancel()
        draft = nil
        if isDirty {
            isDirty = false
            onDirtyChange?()
        }
    }

    /// The session ends with its changes still unsaved (the app quits): the draft stays for next time.
    func close() {
        if isDirty { writeDraft() }
        draftTimer?.invalidate()
        draftTimer = nil
        autosaveWork?.cancel()
        marksWork?.cancel()
    }
}
