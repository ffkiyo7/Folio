import AppKit
import Observation
import SwiftUI
import WebKit

/// One reading window: a folder and one to four panes side by side, each showing a file (Pane). The header,
/// sidebar and menu commands act on the focused pane. Features that come and go (⌘F, ⌘P, ⇧⌘F) are their own
/// objects hung off the window or the pane.
@Observable
final class ReaderModel {
    typealias Content = DocumentState.Content

    /// A reading position: the first visible source line and how far its top is from the window's top.
    struct Anchor: Equatable {
        var line: Int
        var delta: Double
    }

    /// The line under the title: the path, or for a few seconds a short status in its place.
    enum Notice: Equatable { case path, updated, copied, saved, merged }

    static let maxPanes = PaneLayout.maxPanes

    /// Left to right; never empty.
    private(set) var panes: [Pane] = []
    private(set) var focusedID: Pane.ID
    /// Each pane's share of the reading area's width, left to right; they add up to 1.
    var widths: [Double] = [1]
    /// The folder of the focused pane's file, which the sidebar lists.
    private(set) var folder: FolderModel?
    /// The folder ⌘P and ⇧⌘F search, subfolders included: the one the window was opened on. Files opened inside it
    /// keep it; a file outside it (through a link, say) moves it to that file's folder.
    private(set) var root: URL?
    private(set) var notice: Notice = .path
    private(set) var copiedLabel = "已拷贝路径"
    /// The sidebar and the right column as the user left them (⌃⌘S, ⌥⌘I, the buttons for them). One that doesn't
    /// fit beside the reading area is hidden (layoutColumns): the right column first as the window narrows, then
    /// the sidebar; they come back in the other order as it widens.
    private(set) var sidebarWanted = true
    private(set) var inspectorWanted = UserDefaults.standard.bool(forKey: InspectorSection.visibleKey)
    private(set) var sidebarVisible = true
    private(set) var inspectorVisible = UserDefaults.standard.bool(forKey: InspectorSection.visibleKey)
    /// Set while a file or folder is dragged over the window.
    var dropTarget: URL?
    var isDropTargeted = false
    /// Where a file dragged over the panes would land; nil for folders.
    var dropZone: PaneLayout.DropZone?
    /// The pointer while something is dragged over the window, in ReaderView's coordinate space.
    var dropPoint: CGPoint?
    /// The panes' area in ReaderView's coordinate space, for drops.
    @ObservationIgnored var paneAreaFrame: CGRect = .zero
    /// ⌘P panel, while shown.
    var quickOpen: QuickOpen?
    /// ⇧⌘F, while it replaces the sidebar.
    var folderSearch: FolderSearch?
    /// 标出差异: with exactly two panes, both show their lines aligned with the changes tinted (Compare board).
    private(set) var markDifferences = false
    /// Aligned rows that differ, while marking.
    private(set) var differenceCount = 0
    /// The right column's cards in order, as the last change in any window left them. Every file opens with all of
    /// them folded.
    private(set) var inspectorOrder = InspectorSection.order(from: UserDefaults.standard.string(forKey: InspectorSection.orderKey))
    private(set) var foldedSections = Set(InspectorSection.allCases)
    /// A card or note to scroll the column to.
    private(set) var inspectorReveal: InspectorReveal?
    /// The card picked in the notes card. It is dropped once its passage scrolls out of view in the page.
    var selectedAnnotation: String? {
        didSet {
            if selectedAnnotation != oldValue { focused.web.send(.watchAnnotation(selectedAnnotation)) }
        }
    }
    /// The note field to focus once shown: an annotation just made with 添加笔记.
    var editingAnnotation: String?
    /// App-wide Review Mode toggle (docs/review-mode-spec.md §1.1 D1), mirrored from Prefs for reactive UI.
    private(set) var reviewMode = Prefs.reviewMode

    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var styleObserver: NSObjectProtocol?
    @ObservationIgnored private var lastStyle = Prefs.pageStyle
    @ObservationIgnored private var lastKeys = ShortcutStore.shared.readingKeys
    @ObservationIgnored private var lastAutoCopy = Prefs.autoCopy
    @ObservationIgnored private var lastReviewMode = Prefs.reviewMode
    @ObservationIgnored private var translucent = false
    @ObservationIgnored private var comparisonGeneration = 0
    /// Where the comparison was scrolled, kept when it is worked out again after a change.
    @ObservationIgnored private var comparisonScroll: Double?
    /// Whether the pages were last told to number their highlights.
    @ObservationIgnored private var numbered = false

    /// `root` keeps a restored window's search folder when `url` is a file inside it.
    init(url: URL, root: URL? = nil) {
        let first = Pane()
        focusedID = first.id
        first.owner = self
        panes = [first]
        styleObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.defaultsChanged() }
        }
        if url.isDirectory {
            openFolder(url)
        } else {
            if let root = root?.standardizedFileURL, root.contains(url.standardizedFileURL) { self.root = root }
            open(url)
        }
    }

    // MARK: The focused pane

    var focused: Pane { panes.first { $0.id == focusedID } ?? panes[0] }
    var focusedIndex: Int { panes.firstIndex { $0.id == focusedID } ?? 0 }

    var document: DocumentState? { focused.document }
    var web: WebBridge { focused.web }
    var search: DocumentSearch { focused.search }
    var outline: [OutlineItem] { focused.outline }
    var currentHeading: String? { focused.currentHeading }
    var showSource: Bool { focused.showSource }
    var anchor: Anchor? { focused.anchor }
    var restoreAnchor: Anchor? {
        get { focused.restoreAnchor }
        set { focused.restoreAnchor = newValue }
    }

    var fileURL: URL? { focused.fileURL }
    var kind: FileKind { focused.kind }
    var content: Content { focused.content }
    var gone: Bool { focused.gone }
    var encodingLabel: String? { document?.encodingLabel }
    var byteCount: Int { document?.byteCount ?? 0 }

    /// Files open in panes other than the focused one (the sidebar marks them).
    var otherOpenFiles: Set<URL> { Set(panes.filter { $0.id != focusedID }.compactMap(\.fileURL)) }

    var title: String { fileURL?.lastPathComponent ?? folder?.name ?? "Folio" }

    var subtitle: String {
        [subtitlePlace, subtitleExtras].compactMap { $0 }.joined(separator: " · ")
    }

    /// The folder, `~/…` style; the title bar truncates it in the middle. In a git worktree, its name and branch.
    var subtitlePlace: String {
        if let worktree { return [worktree.name, worktree.branch].compactMap { $0 }.joined(separator: " · ") }
        return (fileURL?.deletingLastPathComponent() ?? folder?.url)?.abbreviatedPath ?? ""
    }

    /// The linked worktree the focused file is in.
    private(set) var worktree: Worktree?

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
        root = url.standardizedFileURL
        setFolder(url)
        if let newest = folder?.newestFile {
            open(newest.url)
        } else {
            focused.clear()
            window?.title = title
            Recents.noteOpened(folder: url)
        }
    }

    /// Opens a file in the focused pane.
    func open(_ url: URL, fragment: String? = nil, reveal: (line: Int, query: String)? = nil) {
        open(url, in: focused, fragment: fragment, reveal: reveal)
    }

    func open(_ url: URL, in pane: Pane, fragment: String? = nil, reveal: (line: Int, query: String)? = nil) {
        let url = url.standardizedFileURL
        if url == pane.fileURL {
            pane.load(url, fragment: fragment, reveal: reveal)
            return
        }
        // Another file in a pane with unsaved changes: 存储 / 不存储 / 取消 first (docs/editing-spec.md §2.1).
        if pane.isDirty {
            confirmUnsaved(pane) { [weak self] in self?.open(url, in: pane, fragment: fragment, reveal: reveal) }
            return
        }
        pane.load(url, fragment: fragment, reveal: reveal)
        root = Self.root(for: url, current: root)
        if pane.id == focusedID { focusedFileChanged() }
        foldedSections = Set(InspectorSection.allCases)
        inspectorChanged()
        Recents.noteOpened(file: url)
        Session.scheduleSave()
    }

    /// The folder ⌘P and ⇧⌘F search after opening `url`: the window's while the file is in it, except that a git
    /// worktree inside it (`.claude/worktrees/x`) is searched on its own; else the file's work tree or folder.
    /// A nested repository or submodule doesn't narrow it.
    static func root(for url: URL, current: URL?) -> URL {
        let repo = GitHistory.repository(for: url)
        if let current, current.contains(url) {
            if let worktree = Worktree.of(url)?.root, worktree != current, current.contains(worktree) { return worktree }
            return current
        }
        return repo ?? url.deletingLastPathComponent()
    }

    /// The sidebar and the window's title follow the focused pane's file.
    private func focusedFileChanged() {
        if let url = fileURL { setFolder(url.deletingLastPathComponent()) }
        folder?.shownHidden = fileURL.flatMap { $0.lastPathComponent.hasPrefix(".") ? $0 : nil }
        let worktree = fileURL.flatMap(Worktree.of)
        if worktree != self.worktree { self.worktree = worktree }
        window?.title = title
        window?.representedURL = fileURL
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
        } else {
            for pane in panes { pane.folderChanged() }
        }
    }

    // MARK: Panes

    func focus(_ pane: Pane) {
        guard pane.id != focusedID, panes.contains(where: { $0 === pane }) else { return }
        focusedID = pane.id
        focusedFileChanged()
        inspectorChanged()
        Session.scheduleSave()
    }

    /// Focuses a pane and gives its page the keyboard (a click on its title, ⌥⌘← and ⌥⌘→).
    func select(_ pane: Pane) {
        focus(pane)
        if pane.content == .text { window?.makeFirstResponder(pane.keyView) }
    }

    /// Moves focus one pane left (-1) or right (1).
    func focusNeighbor(_ step: Int) {
        let index = focusedIndex + step
        guard panes.indices.contains(index) else { return }
        select(panes[index])
    }

    func pane(showing url: URL) -> Pane? {
        let url = url.standardizedFileURL
        return panes.first { $0.fileURL == url }
    }

    /// A new pane at `index` (the end by default) showing `url`, which becomes the focused one. A file already
    /// open in a pane focuses that pane instead; with four panes the focused pane shows the file.
    @discardableResult
    func openInNewPane(_ url: URL, at index: Int? = nil, fragment: String? = nil) -> Pane {
        if let existing = pane(showing: url) {
            focus(existing)
            if let fragment { existing.load(url.standardizedFileURL, fragment: fragment) }
            return existing
        }
        guard panes.count < Self.maxPanes else {
            open(url, fragment: fragment)
            return focused
        }
        let pane = makePane()
        let index = min(max(index ?? panes.count, 0), panes.count)
        panes.insert(pane, at: index)
        widths = PaneLayout.equal(panes.count)
        panesChanged()
        open(url, in: pane, fragment: fragment)
        focus(pane)
        // Keys (j, k, ⌘F…) go to the new pane once it is in the window.
        DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(pane.web.view) }
        return pane
    }

    /// Closes a pane; the last one stays (closing it closes the window).
    func closePane(_ pane: Pane) {
        guard panes.count > 1, let index = panes.firstIndex(where: { $0 === pane }) else { return }
        if pane.isDirty {
            confirmUnsaved(pane) { [weak self] in self?.closePane(pane) }
            return
        }
        let wasFocused = pane.id == focusedID
        pane.close()
        panes.remove(at: index)
        widths = PaneLayout.removing(widths, at: index)
        panesChanged()
        if wasFocused {
            let next = panes[max(0, index - 1)]
            focusedID = next.id
            focusedFileChanged()
            if next.content == .text { window?.makeFirstResponder(next.keyView) }
        }
        inspectorChanged()
        Session.scheduleSave()
    }

    /// ⌘W: the focused pane while there are several, else the window.
    func closeFocusedPaneOrWindow() {
        if panes.count > 1 { closePane(focused) } else { window?.performClose(nil) }
    }

    private func makePane() -> Pane {
        let pane = Pane()
        pane.owner = self
        if translucent { pane.web.view.underPageBackgroundColor = .clear }
        return pane
    }

    /// Restores a saved window's panes after the first, and their widths (Session). Files that are gone are left out.
    func restorePanes(_ saved: [(url: URL, anchor: Anchor?)], focused focusIndex: Int, widths savedWidths: [Double]) {
        for entry in saved where panes.count < Self.maxPanes {
            guard FileManager.default.fileExists(atPath: entry.url.path), pane(showing: entry.url) == nil else { continue }
            let pane = makePane()
            pane.restoreAnchor = entry.anchor
            panes.append(pane)
            open(entry.url, in: pane)
        }
        widths = savedWidths.count == panes.count ? PaneLayout.normalized(savedWidths) : PaneLayout.equal(panes.count)
        if panes.indices.contains(focusIndex) { focus(panes[focusIndex]) }
    }

    /// Marking differences needs exactly two panes.
    private func panesChanged() {
        if markDifferences && panes.count != 2 { setMarkDifferences(false) }
    }

    // MARK: Right column

    /// A card that is in the column and unfolded.
    func isShowing(_ section: InspectorSection) -> Bool {
        inspectorVisible && !foldedSections.contains(section)
    }

    /// 显示批注 (⌥⌘A): the notes card shows, and the pages number their highlights.
    var notesVisible: Bool { isShowing(.notes) }

    /// The header's right-column button.
    func toggleInspector() {
        setInspectorWanted(!inspectorVisible)
    }

    /// Shows the column with `section` unfolded and scrolled into view.
    func show(_ section: InspectorSection) {
        if foldedSections.contains(section) { setFolded(section, false) }
        if !inspectorVisible { setInspectorWanted(true) }
        reveal(section.rawValue)
    }

    /// A comment bubble on a page, or ⇧⌘M's card: the 评论 card with the pane's selected thread in view.
    func showComments(_ pane: Pane? = nil) {
        if let pane, pane.id != focusedID { focus(pane) }
        show(.comments)
        if let id = focused.comments.selected { reveal("comment-" + id) }
    }

    func setFolded(_ section: InspectorSection, _ folded: Bool) {
        guard foldedSections.contains(section) != folded else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            if folded { foldedSections.insert(section) } else { foldedSections.remove(section) }
        }
        inspectorChanged()
    }

    /// Dragging a card by its grip, or 上移 / 下移 in its menu.
    func moveSection(_ section: InspectorSection, to index: Int) {
        inspectorOrder = InspectorSection.moving(section, to: index, in: inspectorOrder)
        UserDefaults.standard.set(inspectorOrder.map(\.rawValue).joined(separator: ","), forKey: InspectorSection.orderKey)
    }

    /// Scrolls the column to a card (its section's raw value) or a note (its id).
    func reveal(_ target: String) {
        inspectorReveal = InspectorReveal(target: target, serial: (inspectorReveal?.serial ?? 0) + 1)
    }

    private func setInspectorWanted(_ wanted: Bool) {
        inspectorWanted = wanted
        UserDefaults.standard.set(wanted, forKey: InspectorSection.visibleKey)
        if wanted { makeRoom() } else { updateColumns() }
    }

    /// Brings the panes in line with what the column shows: the focused page marks the search matches while the
    /// search card shows, the pages number their highlights while the notes card does, and the focused file's history
    /// loads while the timeline card does. Folding or hiding the timeline puts diffs back to the document. Called
    /// after anything that changes one of these; it does nothing when nothing changed.
    func inspectorChanged() {
        if notesVisible != numbered {
            numbered = notesVisible
            if !numbered {
                selectedAnnotation = nil
                editingAnnotation = nil
            }
            for pane in panes { pane.sendAnnotations() }
        }
        for pane in panes {
            if pane.id == focusedID && isShowing(.search) && pane.content == .text { pane.search.open() } else { pane.search.close() }
        }
        guard isShowing(.timeline), !comparing else {
            for pane in panes { closeTimeline(pane) }
            return
        }
        // Other panes keep a history only while it shows a diff.
        for pane in panes where pane.id != focusedID && pane.diffTimeline == nil { pane.timeline = nil }
        let pane = focused
        if pane.timeline == nil, let url = pane.fileURL, pane.content == .text {
            let timeline = Timeline(pane: pane, url: url)
            pane.timeline = timeline
            timeline.start()
        }
    }

    // MARK: Search

    /// ⌘F: the search card, with the keyboard in its field.
    func find() {
        guard content == .text else { return }
        // The source view has the text system's find bar.
        if focused.showsEditor, let editor = focused.session?.editor {
            editor.find(.showFindInterface)
            return
        }
        show(.search)
        focused.search.focus()
    }

    /// ⌘G / ⇧⌘G; with nothing found yet, ⌘F.
    func findStep(_ delta: Int) {
        if focused.showsEditor, let editor = focused.session?.editor {
            editor.find(delta > 0 ? .nextMatch : .previousMatch)
            return
        }
        if isShowing(.search) && focused.search.count > 0 { focused.search.step(delta) } else { find() }
    }

    /// Esc in an empty search field: the keyboard goes back to the page.
    func focusPage() {
        if content == .text { window?.makeFirstResponder(focused.keyView) }
    }

    // MARK: Timeline

    /// ⌥⌘T: the timeline card, or folds it (which puts the document back).
    func toggleTimeline() {
        if isShowing(.timeline) { setFolded(.timeline, true) } else { show(.timeline) }
    }

    /// Opens the timeline card and selects the review baseline snapshot (or latest snapshot / Git HEAD)
    /// to compare against the current file (docs/review-mode-spec.md §4 step 3).
    func showReviewDiff(for pane: Pane) {
        CommentPopover.close()
        CommentComposer.close()
        if pane.id != focusedID { focus(pane) }
        if comparing { setMarkDifferences(false) }
        if pane.editing { pane.stopEditing() }
        let baseline = pane.comments.reviewBaseline
        Task {
            await LocalSnapshots.shared.settle()
            guard panes.contains(where: { $0 === pane }) else { return }
            show(.timeline)
            pane.timeline?.selectBaseline(baseline)
        }
    }

    /// ⌥⌘R: app-wide review mode toggle, synced immediately in this window and across other windows via UserDefaults.
    func toggleReviewMode() {
        Prefs.reviewMode = !Prefs.reviewMode
        syncReviewMode()
    }

    func syncReviewMode() {
        let review = Prefs.reviewMode
        guard review != lastReviewMode else { return }
        lastReviewMode = review
        reviewMode = review
        if !review {
            CommentPopover.close()
            CommentComposer.close()
        }
        for pane in panes { pane.web.send(.setReviewMode(review)) }
    }

    func closeTimeline(_ pane: Pane) {
        guard let timeline = pane.timeline else { return }
        pane.timeline = nil
        if timeline.showingDiff { pane.showDocument() }
    }

    // MARK: Annotations

    func toggleNotes() {
        if notesVisible { hideNotes() } else { showNotes() }
    }

    /// The notes card, scrolled to the picked note.
    func showNotes(selecting id: String? = nil, editing: Bool = false) {
        selectedAnnotation = id
        editingAnnotation = editing ? id : nil
        show(.notes)
        if let id { reveal(id) }
    }

    /// Folds the notes card.
    func hideNotes() {
        setFolded(.notes, true)
    }

    /// A click on a highlight shows its card.
    func annotationClicked(_ id: String, in pane: Pane) {
        focus(pane)
        showNotes(selecting: id)
    }

    /// The reader has scrolled away from the picked note's passage.
    func annotationLeft(_ id: String) {
        if selectedAnnotation == id { selectedAnnotation = nil }
    }

    /// The selection's context menu: 高亮 and 添加笔记….
    func annotateSelection(withNote: Bool) {
        focused.web.send(.annotateSelection(.yellow, withNote: withNote))
    }

    // MARK: Compare

    var canMarkDifferences: Bool { panes.count == 2 && panes.allSatisfy { $0.content == .text } }
    var comparing: Bool { markDifferences && canMarkDifferences }

    func setMarkDifferences(_ on: Bool) {
        guard on != markDifferences, !on || panes.count == 2 else { return }
        markDifferences = on
        comparisonScroll = nil
        if on {
            CommentPopover.close()
            CommentComposer.close()
            for pane in panes where pane.timeline != nil { pane.timeline = nil }
            refreshComparison()
        } else {
            differenceCount = 0
            for pane in panes { pane.showDocument() }
        }
        inspectorChanged()
    }

    /// "与当前文件对比": the focused file on the left, `url` on the right, differences marked.
    func compare(with url: URL) {
        let url = url.standardizedFileURL
        guard url != fileURL else {
            NSSound.beep()
            return
        }
        let keep = focused
        for pane in panes where pane !== keep { closePane(pane) }
        openInNewPane(url, at: 1)
        setMarkDifferences(true)
    }

    /// 对调左右.
    func swapPanes() {
        guard panes.count == 2 else { return }
        panes.swapAt(0, 1)
        widths.reverse()
        if comparing { refreshComparison() }
        Session.scheduleSave()
    }

    /// Works the comparison out again (on, after a change in either file, after swapping).
    func refreshComparison() {
        guard comparing, let old = panes[0].document?.text, let new = panes[1].document?.text else { return }
        comparisonGeneration += 1
        let generation = comparisonGeneration
        let restore = comparisonScroll
        let left = panes[0], right = panes[1]
        Task {
            let (a, b, rows) = await Task.detached(priority: .userInitiated) { () -> ([String], [String], [LineDiff.Row]) in
                let a = LineDiff.lines(old), b = LineDiff.lines(new)
                return (a.map(String.init), b.map(String.init), LineDiff.aligned(LineDiff.ops(a, b)))
            }.value
            guard generation == comparisonGeneration, comparing else { return }
            differenceCount = rows.count { $0.kind != .same }
            left.web.send(.renderDiff(DiffPayload(layout: .left, old: a, new: b, rows: rows, sync: true, restore: restore)))
            right.web.send(.renderDiff(DiffPayload(layout: .right, old: a, new: b, rows: rows, sync: true, restore: restore)))
        }
    }

    /// One side of the comparison scrolled: the other follows.
    func paneScrolled(_ pane: Pane, to top: Double) {
        guard comparing else { return }
        comparisonScroll = top
        for other in panes where other !== pane { other.web.send(.scrollTop(top)) }
    }

    // MARK: Showing the document

    /// A pane's file changed on disk.
    func paneUpdated(_ pane: Pane) {
        if pane.id == focusedID && Prefs.reloadNotice { showNotice(.updated, for: 3.5) }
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
        focused.reload()
    }

    /// Body text settings, reading keys and 自动拷贝 apply to the open pages at once.
    private func defaultsChanged() {
        let style = Prefs.pageStyle
        if style != lastStyle {
            lastStyle = style
            for pane in panes { pane.web.send(.setStyle(style)) }
        }
        let keys = ShortcutStore.shared.readingKeys
        if keys != lastKeys {
            lastKeys = keys
            for pane in panes { pane.web.send(.setKeys(keys)) }
        }
        let autoCopy = Prefs.autoCopy
        if autoCopy != lastAutoCopy {
            lastAutoCopy = autoCopy
            for pane in panes { pane.web.send(.setAutoCopy(autoCopy)) }
        }
        syncReviewMode()
        // The source view follows the body text size, and the 编辑 settings.
        let fontSize = Prefs.fontSize, lineNumbers = Prefs.editorLineNumbers, spelling = Prefs.editorSpellCheck
        for editor in panes.compactMap({ $0.session?.editor }) {
            editor.updateStyle(fontSize: fontSize)
            if editor.showsLineNumbers != lineNumbers { editor.showsLineNumbers = lineNumbers }
            if editor.textView.isContinuousSpellCheckingEnabled != spelling { editor.textView.isContinuousSpellCheckingEnabled = spelling }
            if editor.focusMode != Prefs.editorFocusMode { editor.focusMode = Prefs.editorFocusMode }
            if editor.typewriter != Prefs.editorTypewriter { editor.typewriter = Prefs.editorTypewriter }
        }
    }

    func openAsTextAnyway() {
        focused.openAsTextAnyway()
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
            guard let text = await web.selectionMarkdown(), !text.isEmpty else { return }
            Pasteboard.copy(text)
        }
    }

    func copyAllAsRichText() {
        Task {
            guard let doc = await web.documentRich() else { return }
            if doc.html.isEmpty {
                Pasteboard.copy(doc.text)
            } else {
                Pasteboard.copy(html: "<meta charset=\"utf-8\">" + doc.html, plain: doc.text)
            }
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
        focused.toggleSource()
    }

    // MARK: Editing

    /// "1,234 字 · 5,678 字符 · 约 6 分钟", for the selection in the source view when there is one.
    var countsLine: String? {
        let pane = focused
        guard pane.content == .text, pane.kind.isMarkdown || pane.kind == .text else { return nil }
        var text = pane.session?.text ?? document?.text ?? ""
        var selected = false
        if pane.showsEditor, let editor = pane.session?.editor, editor.selection.length > 0 {
            text = (editor.text as NSString).substring(with: editor.selection)
            selected = true
        }
        let c = TextStats.count(text)
        let n = { (v: Int) in v.formatted(.number) }
        var parts = ["\(n(c.words)) 字", "\(n(c.characters)) 字符"]
        if !selected { parts.append("约 \(c.minutes) 分钟") }
        return (selected ? "已选 " : "") + parts.joined(separator: " · ")
    }

    /// Files with unsaved changes in this window (the sidebar marks them).
    var unsavedFiles: Set<URL> { Set(panes.filter(\.isDirty).compactMap(\.fileURL)) }

    /// Some pane has unsaved changes (the close button's dot).
    var isDirty: Bool { panes.contains { $0.isDirty } }

    func dirtyChanged() {
        window?.isDocumentEdited = isDirty
    }

    /// 已保存 and 已合并外部改动 take the path line's place for a moment.
    func editNotice(_ notice: Notice, from pane: Pane) {
        guard pane.id == focusedID else { return }
        if notice == .updated && !Prefs.reloadNotice { return }
        showNotice(notice, for: notice == .saved ? 1.8 : 3.5)
    }

    /// ⌘S.
    func save() {
        if focused.session == nil { NSSound.beep() } else { focused.save() }
    }

    func formatBold() { focused.formatBold() }
    func formatItalic() { focused.formatItalic() }
    func formatLink() { focused.formatLink() }

    /// 存储 / 不存储 / 取消 for one pane; `then` runs once its changes are saved or dropped.
    func confirmUnsaved(_ pane: Pane, then: @escaping () -> Void) {
        SavePrompt.ask(pane.title, in: window) { choice in
            switch choice {
            case .save: if pane.save() { then() }
            case .discard:
                pane.discardChanges()
                then()
            case .cancel: break
            }
        }
    }

    /// 放弃更改 when quitting: nothing is kept.
    func discardAll() {
        for pane in panes where pane.isDirty { pane.discardChanges() }
    }

    /// The window has closed: buffers still unsaved keep their drafts.
    func endSessions() {
        for pane in panes { pane.endSession() }
    }

    /// The window is closing: each pane with unsaved changes is asked in turn. `done(true)` lets it close.
    func confirmClose(_ done: @escaping (Bool) -> Void) {
        guard let pane = panes.first(where: \.isDirty) else {
            done(true)
            return
        }
        focus(pane)
        SavePrompt.ask(pane.title, in: window) { [weak self] choice in
            switch choice {
            case .save:
                guard pane.save() else { return done(false) }
            case .discard: pane.discardChanges()
            case .cancel: return done(false)
            }
            guard let self else { return done(true) }
            // The next sheet once this one is gone.
            DispatchQueue.main.async { self.confirmClose(done) }
        }
    }

    func toggleSidebar() {
        setSidebarWanted(!sidebarVisible)
    }

    private func setSidebarWanted(_ wanted: Bool) {
        sidebarWanted = wanted
        if wanted { makeRoom() } else { updateColumns() }
    }

    // MARK: Finding

    /// ⌘P, and the same panel for 在分屏中打开… and 与…对比…; asked again for the same purpose, it closes.
    func showQuickOpen(_ purpose: QuickOpen.Purpose = .open) {
        if let quickOpen, quickOpen.purpose == purpose {
            self.quickOpen = nil
        } else {
            quickOpen = QuickOpen(folder: folder, root: root, purpose: purpose)
        }
    }

    func pickQuickOpen(_ row: QuickOpen.Row, newPane: Bool = false) {
        let purpose = quickOpen?.purpose ?? .open
        // A folder offered as a completion goes into the field, to keep typing in it.
        if row.kind == .path, row.isFolder, let text = row.completion, let quickOpen {
            quickOpen.query = text
            return
        }
        quickOpen = nil
        if row.kind == .path && row.isFolder {
            WindowManager.shared.open([row.url])
            return
        }
        let fragment = row.headingIndex.map { ":h\($0)" }
        switch purpose {
        case .open where !newPane, .path where !newPane:
            open(row.url, fragment: fragment)
        case .open, .split, .path:
            openInNewPane(row.url, fragment: fragment)
        case .compare:
            compare(with: row.url)
        }
    }

    /// 在分屏中打开… and 与…对比… need a folder to pick from.
    var canPickFiles: Bool { folder != nil || root != nil }

    func toggleFolderSearch() {
        if let folderSearch {
            // A second ⇧⌘F while the field is not focused brings focus back instead of closing.
            folderSearch.focus()
            return
        }
        guard let root = root ?? folder?.url else { return }
        folderSearch = FolderSearch(root: root)
        if !sidebarVisible { setSidebarWanted(true) }
    }

    func closeFolderSearch() {
        folderSearch = nil
    }

    func pickFolderHit(_ url: URL, _ hit: FolderSearch.Hit) {
        guard let query = folderSearch?.query, !query.isEmpty else { return }
        folderSearch?.current = (url, hit.line)
        open(url, reveal: (hit.line, query))
    }

    /// Outline clicks: the page glides to the heading.
    func scrollTo(heading id: String) {
        focused.scrollTo(heading: id)
    }

    /// Window opacity below 100 %: the window stops painting its own background, so the blurred desktop
    /// behind it shows through one translucent surface under both the sidebar and the page.
    func setTranslucent(_ on: Bool) {
        translucent = on
        window?.isOpaque = !on
        window?.backgroundColor = on ? .clear : .windowBackgroundColor
        for pane in panes { pane.web.view.underPageBackgroundColor = on ? .clear : Palette.documentBackground }
    }

    func updateDocumentAccent() {
        for pane in panes { pane.web.send(.setAccent(Prefs.documentAccentHex)) }
    }

    /// Links in the document: local text files open in Folio (in the pane, a new pane or a new window), folders
    /// in the file manager, the rest elsewhere.
    func followLink(_ href: String, newWindow: Bool, newPane: Bool = false) {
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
        } else if newPane {
            openInNewPane(target, at: focusedIndex + 1, fragment: fragment)
        } else if newWindow || Prefs.linkTarget == .newWindow {
            WindowManager.shared.openInNewWindow(target)
        } else {
            open(target, fragment: fragment)
        }
    }

    // MARK: Dropping files (ReaderWindow)

    /// `point` is in ReaderView's coordinate space.
    func dragEntered(_ url: URL?, at point: CGPoint) {
        isDropTargeted = true
        dropTarget = url
        dropZone = nil
        updateDropZone(at: point)
    }

    func dragMoved(to point: CGPoint) {
        updateDropZone(at: point)
    }

    func dragEnded() {
        isDropTargeted = false
        dropTarget = nil
        dropZone = nil
        dropPoint = nil
    }

    func drop(_ urls: [URL], at point: CGPoint) {
        updateDropZone(at: point)
        let zone = dropZone
        dragEnded()
        handleDrop(urls, zone: zone)
    }

    func updateDropZone(at location: CGPoint) {
        if dropPoint != location { dropPoint = location }
        guard dropTarget?.isDirectory != true else {
            dropZone = nil
            return
        }
        let x = location.x - paneAreaFrame.minX
        // Over the sidebar a file replaces the focused pane's, as drops did before split view.
        let zone = x < 0 ? .replace(focusedIndex) : PaneLayout.zone(at: x, widths: widths, total: paneAreaFrame.width)
        if zone != dropZone { dropZone = zone }
    }

    /// Dropped on the window: folders open in a new window; the first file opens where it was dropped (or, when it
    /// is already open in a pane, focuses that pane), the others in new windows.
    func handleDrop(_ urls: [URL], zone: PaneLayout.DropZone? = nil) {
        var openedHere = false
        for url in urls {
            if url.isDirectory || openedHere {
                WindowManager.shared.openInNewWindow(url)
                continue
            }
            openedHere = true
            if let existing = pane(showing: url) {
                focus(existing)
                continue
            }
            switch zone ?? .replace(focusedIndex) {
            case .replace(let index):
                let pane = panes[min(max(index, 0), panes.count - 1)]
                open(url, in: pane)
                focus(pane)
            case .insert(let index):
                openInNewPane(url, at: index)
            }
        }
    }

    // MARK: Window width

    /// The reading area never gets narrower than this.
    var minReadingWidth: Double { PaneLayout.minReadingWidth(panes: panes.count) }

    /// The side columns' widths, as their edges were last dragged.
    private var columnWidths: (sidebar: Double, inspector: Double) {
        let defaults = UserDefaults.standard
        return (defaults.object(forKey: SidebarView.widthKey) as? Double ?? SidebarView.defaultWidth,
                defaults.object(forKey: InspectorSection.widthKey) as? Double ?? Inspector.defaultWidth)
    }

    /// The window or a column was resized: the side columns that fit beside the reading area show. The window's
    /// own frame decides, not the width SwiftUI lays the view out at, which passes through odd sizes while a window
    /// is set up.
    func layoutColumns() {
        updateColumns()
    }

    /// The window can't be made narrower than the reading area, and grows when a split needs more room.
    func fitWindow() {
        guard let window else { return }
        window.minSize.width = minReadingWidth
        if window.frame.width < minReadingWidth { grow(window, to: minReadingWidth) }
        updateColumns()
    }

    private func updateColumns() {
        let widths = columnWidths
        let shown = window.map {
            PaneLayout.columns(width: $0.frame.width, reading: minReadingWidth, sidebar: sidebarWanted ? widths.sidebar : nil,
                               inspector: inspectorWanted ? widths.inspector : nil)
        } ?? PaneLayout.Columns(sidebar: sidebarWanted, inspector: inspectorWanted)
        guard shown.sidebar != sidebarVisible || shown.inspector != inspectorVisible else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            sidebarVisible = shown.sidebar
            inspectorVisible = shown.inspector
        }
        inspectorChanged()
    }

    /// A column asked for that doesn't fit: the window grows to make room for it, as far as the screen allows.
    private func makeRoom() {
        if let window {
            let widths = columnWidths
            let needed = minReadingWidth + (sidebarWanted ? widths.sidebar : 0) + (inspectorWanted ? widths.inspector : 0)
            if window.frame.width < needed { grow(window, to: needed) }
        }
        updateColumns()
    }

    private func grow(_ window: NSWindow, to width: Double) {
        var frame = window.frame
        frame.size.width = width
        if let screen = window.screen?.visibleFrame {
            frame.size.width = min(width, screen.width)
            frame.origin.x = min(frame.minX, screen.maxX - frame.width)
        }
        window.setFrame(frame, display: true, animate: true)
    }
}
