import AppKit
import Observation

/// One file shown in a reading window. A window holds one to four panes side by side (docs/feature-plan.md §5);
/// the focused one drives the header, the sidebar and the menu commands. Each pane has its own web view, search
/// and reading position; the folder, ⌘P and ⇧⌘F belong to the window (ReaderModel).
@Observable
final class Pane: Identifiable {
    typealias Content = DocumentState.Content
    typealias Anchor = ReaderModel.Anchor

    let id = UUID()
    /// The open file; nil in a folder window whose folder has nothing to open.
    private(set) var document: DocumentState?
    /// The source view (Markdown) or the editable text (plain text) shows instead of the page
    /// (docs/editing-spec.md §1.1). The buffer outlives it while it has unsaved changes.
    private(set) var editing = false
    /// The file being edited: from the first ⌘U until the buffer is saved or dropped and the page shows again.
    private(set) var session: EditSession?
    /// Where the reader is in the open file, as last reported by the page.
    @ObservationIgnored private(set) var anchor: Anchor?
    /// Applied by the first render of the file, for session restore.
    @ObservationIgnored var restoreAnchor: Anchor?
    var outline: [OutlineItem] = []
    var currentHeading: String?
    let search = DocumentSearch()
    /// The file's kani comments (docs/editing-spec.md §4).
    let comments = CommentThreads()
    /// The file's history while the timeline card shows it; once a version is picked, the pane shows its diff
    /// against the file.
    var timeline: Timeline?
    /// The file's annotations, oldest first.
    private(set) var annotations: [Annotation] = []
    /// As the page last placed them: found ones in document order, and those whose text is gone.
    private(set) var placedIDs: [String] = []
    private(set) var missingIDs: [String] = []
    /// Where the page is scrolled to, as it last said.
    @ObservationIgnored private(set) var scrollMetrics = ScrollMetrics.zero
    /// The window's scroll bar, while this is the focused pane.
    @ObservationIgnored weak var scroller: EdgeScrollerView?

    @ObservationIgnored let web = WebBridge()
    /// The window the pane is in.
    @ObservationIgnored weak var owner: ReaderModel?
    @ObservationIgnored private var pendingFragment: String?
    @ObservationIgnored private var pendingReveal: (line: Int, query: String)?
    @ObservationIgnored private var outlineWork: DispatchWorkItem?
    /// A draft left from last time is looked for once per file.
    @ObservationIgnored private var checkedDraft = false

    init() {
        web.pane = self
        search.bridge = web
        comments.pane = self
        web.send(.setKeys(ShortcutStore.shared.readingKeys))
        web.send(.setAutoCopy(Prefs.autoCopy))
        web.send(.setReviewMode(Prefs.reviewMode))
    }

    var fileURL: URL? { document?.url }
    var kind: FileKind { document?.kind ?? .text }
    var content: Content { document?.content ?? .noFile }
    var gone: Bool { document?.gone ?? false }
    var title: String { fileURL?.lastPathComponent ?? "" }

    // MARK: Opening

    /// Shows `url` (standardized by the caller). The same file again only applies the fragment or hit.
    func load(_ url: URL, fragment: String? = nil, reveal: (line: Int, query: String)? = nil) {
        if url == fileURL {
            if let fragment { web.send(.scrollToHeading(id: fragment, smooth: false)) }
            if let reveal {
                if content == .text { web.send(.reveal(line: reveal.line, query: reveal.query)) } else { pendingReveal = reveal }
            }
            return
        }
        document?.close()
        timeline = nil
        endSession()
        let document = DocumentState(url: url)
        document.onChange = { [weak self] change in self?.documentChanged(change) }
        self.document = document
        anchor = nil
        editing = false
        checkedDraft = false
        outline = []
        currentHeading = nil
        pendingFragment = fragment
        pendingReveal = reveal
        annotations = AnnotationStore.list(url.standardizedFileURL.path)
        comments.load(url)
        placedIDs = []
        missingIDs = []
        sendAnnotations()
        document.start()
    }

    /// A folder window with nothing to open.
    func clear() {
        endSession()
        editing = false
        document?.close()
        document = nil
        comments.load(nil)
        annotations = []
        outline = []
        currentHeading = nil
    }

    /// The pane is going away: nothing from its file arrives any more.
    func close() {
        comments.close()
        endSession()
        document?.close()
        timeline = nil
        search.close()
    }

    /// The timeline while it shows a picked version's diff.
    var diffTimeline: Timeline? { timeline?.showingDiff == true ? timeline : nil }

    /// Showing a diff (timeline or compare) instead of the document.
    var showsDiff: Bool { diffTimeline != nil || owner?.comparing == true }

    func folderChanged() {
        document?.folderChanged()
    }

    // MARK: Showing the document

    private func documentChanged(_ change: DocumentState.Change) {
        switch change {
        case .text(_, true, _) where session != nil:
            // Being edited: the buffer decides what to do with the change (EditSession.diskChanged).
            guard let document, let session else { return }
            session.diskChanged(TextFormat.normalize(document.text))
            if !showsEditor { showCurrent() }
            if document.kind != .log { LocalSnapshots.shared.note(document.url, text: document.text) }
            owner?.inspectorChanged()
        case .text(let previous, let preserve, let external):
            if !preserve { lookForDraft() }
            if let timeline = diffTimeline {
                timeline.currentChanged()
            } else if owner?.comparing == true {
                owner?.refreshComparison()
            } else {
                render(preserve: preserve, previous: previous)
            }
            if external { owner?.paneUpdated(self) }
            if let document, document.kind != .log { LocalSnapshots.shared.note(document.url, text: document.text) }
            // A file that has just loaded can show its history now.
            owner?.inspectorChanged()
        case .appended(let text):
            if let timeline = diffTimeline {
                timeline.currentChanged()
            } else if owner?.comparing == true {
                owner?.refreshComparison()
            } else {
                web.send(.append(text))
                search.refresh()
            }
            owner?.paneUpdated(self)
        case .stale(let stale):
            web.send(.setStale(stale))
        case .cleared:
            outline = []
        case .ownWrite:
            if let document { LocalSnapshots.shared.note(document.url, text: document.text) }
        case .changedUnread:
            session?.diskChangedUnread()
        }
    }

    /// Whatever the pane shows instead of the editor, again: a diff, the comparison, or the page (with the buffer).
    private func showCurrent() {
        if session?.showingDiff == true {
            renderEditDiff()
        } else if let timeline = diffTimeline {
            timeline.currentChanged()
        } else if owner?.comparing == true {
            owner?.refreshComparison()
        } else {
            render(preserve: true)
        }
    }

    /// `previous` is the text before a change on disk, for the "after reload" setting.
    func render(preserve: Bool, previous: String? = nil) {
        guard let document else { return }
        // Unsaved changes show on the page too (docs/editing-spec.md §1.1).
        var payload = RenderPayload(text: session?.text ?? document.text, kind: .text, accent: Prefs.documentAccentHex, style: Prefs.pageStyle)
        payload.preserve = preserve
        payload.stale = document.gone
        if let previous {
            switch Prefs.afterReload {
            case .keep: break
            case .jump: payload.jump = ReaderModel.firstChangedLine(previous, document.text)
            case .end: payload.toEnd = true
            }
        }
        payload.base = document.url.deletingLastPathComponent()
        payload.fragment = pendingFragment
        pendingFragment = nil
        if !preserve { payload.restore = restoreAnchor }
        restoreAnchor = nil
        payload.reveal = pendingReveal
        pendingReveal = nil
        switch document.kind {
        case .markdown:
            payload.kind = .markdown
            payload.dateLine = DocumentDate.line(text: document.text, modified: document.modified)
        case .code(let language, _):
            payload.kind = .code
            payload.language = language
        case .log:
            payload.kind = .log
        case .text:
            payload.kind = .text
        }
        web.send(.render(payload))
        comments.refresh(payload.text)
        search.refresh()
    }

    /// ⌘R, and the only way to see a change while automatic refresh is off.
    func reload() {
        document?.reload()
    }

    func scrollMetricsChanged(_ metrics: ScrollMetrics, fromEditor: Bool = false) {
        // Only the view that shows drives the scroll bar.
        guard fromEditor == showsEditor else { return }
        scrollMetrics = metrics
        scroller?.metricsChanged(metrics, from: self)
    }

    func anchorChanged(_ anchor: Anchor) {
        // A diff has no source lines; the position in the document stays for when it comes back.
        guard !showsDiff, !showsEditor else { return }
        self.anchor = anchor
        Session.scheduleSave()
    }

    /// Back from a diff to the document, where the reader was.
    func showDocument() {
        restoreAnchor = anchor
        render(preserve: false)
    }

    /// After the web content process restarts.
    /// After the page's process ended: a fresh page knows nothing yet.
    func rerender() {
        web.send(.setKeys(ShortcutStore.shared.readingKeys))
        web.send(.setAutoCopy(Prefs.autoCopy))
        web.send(.setReviewMode(Prefs.reviewMode))
        sendAnnotations()
        comments.send()
        guard content == .text, !showsEditor else { return }
        if session?.showingDiff == true { renderEditDiff() } else if let timeline = diffTimeline { timeline.currentChanged() } else if owner?.comparing == true { owner?.refreshComparison() } else { render(preserve: false) }
    }

    func openAsTextAnyway() {
        document?.openAsTextAnyway()
    }

    /// Outline clicks: the page glides to the heading; in the source view the caret goes to its line.
    func scrollTo(heading id: String) {
        if showsEditor, let line = SourceOutline.line(of: id), let session {
            session.editor.moveCaret(toLine: line)
            currentHeading = id
            return
        }
        web.send(.scrollToHeading(id: id, smooth: true))
        currentHeading = id
    }

    // MARK: Annotations

    /// Rendered Markdown and plain text can be annotated.
    var annotatable: Bool {
        guard content == .text, !showsDiff, !editing else { return false }
        return kind.isMarkdown || kind == .text
    }

    func sendAnnotations() {
        web.send(.setAnnotations(annotations, numbers: owner?.notesVisible ?? false))
    }

    func annotate(_ draft: AnnotationDraft) {
        guard let url = fileURL else { return }
        let annotation = Annotation(id: UUID().uuidString, path: url.standardizedFileURL.path, quote: draft.quote, prefix: draft.prefix,
                                    suffix: draft.suffix, line: draft.line, color: draft.color, note: "", created: .now)
        AnnotationStore.add(annotation)
        annotations.append(annotation)
        sendAnnotations()
        if draft.withNote { owner?.showNotes(selecting: annotation.id, editing: true) }
    }

    func annotationsPlaced(found: [String], missing: [String]) {
        placedIDs = found
        missingIDs = missing
    }

    func update(_ annotation: Annotation) {
        guard let i = annotations.firstIndex(where: { $0.id == annotation.id }) else { return }
        let recolored = annotations[i].color != annotation.color
        annotations[i] = annotation
        AnnotationStore.update(annotation)
        if recolored { sendAnnotations() }
    }

    func deleteAnnotation(_ id: String) {
        AnnotationStore.delete(id)
        annotations.removeAll { $0.id == id }
        missingIDs.removeAll { $0 == id }
        sendAnnotations()
    }

    /// Clicks, right clicks and keyboard focus in the page make this the window's current pane.
    func activate() {
        owner?.focus(self)
    }
}

// MARK: - Editing (docs/editing-spec.md §1–3)

extension Pane {
    /// Markdown and plain text can be edited; code, logs and binary files only read.
    var canEdit: Bool {
        (content == .text || content == .empty) && (kind.isMarkdown || kind == .text)
    }

    /// The source view is what shows (not the page, nor a diff).
    var showsEditor: Bool {
        editing && session != nil && !showsDiff && session?.showingDiff != true
    }

    /// Kept for the menus: Markdown's source view is the editor.
    var showSource: Bool { editing }

    var isDirty: Bool { session?.isDirty ?? false }

    /// What takes the keyboard in this pane.
    var keyView: NSView { showsEditor ? session!.editor.textView : web.view }

    /// ⌘U and the pencil: the page and the source view swap in place, the reading position kept.
    func toggleSource() {
        guard canEdit else { return }
        if editing { stopEditing() } else { startEditing() }
    }

    func startEditing(at target: Anchor? = nil) {
        guard canEdit else { return }
        CommentPopover.close()
        CommentComposer.close()
        // A diff can't be edited: it goes first.
        if diffTimeline != nil { owner?.closeTimeline(self) }
        if owner?.comparing == true { owner?.setMarkDifferences(false) }
        let session = ensureSession()
        let target = target ?? anchor
        editing = true
        if kind.isMarkdown { outline = SourceOutline.items(session.text) } else { outline = [] }
        // Once the view is in the window and laid out.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.editing, self.session === session else { return }
            session.editor.layoutColumn()
            if let target { session.editor.moveCaret(toLine: target.line, delta: target.delta) }
            self.owner?.window?.makeFirstResponder(session.editor.textView)
            self.scrollMetricsChanged(session.editor.metrics, fromEditor: true)
            self.caretMoved()
        }
    }

    func stopEditing() {
        guard editing, let session else { return }
        let target = session.editor.readingAnchor()
        editing = false
        // Saved (or never changed): the undo history goes with it (docs/editing-spec.md §1.6).
        if !session.isDirty && session.banner == nil { endSession() }
        restoreAnchor = target
        render(preserve: false)
        owner?.window?.makeFirstResponder(web.view)
    }

    @discardableResult
    private func ensureSession() -> EditSession {
        if let session { return session }
        let document = document!
        let root = GitHistory.repository(for: document.url) ?? owner?.root
        let session = EditSession(url: document.url, text: TextFormat.normalize(document.text), format: document.format,
                                  markdown: kind.isMarkdown, root: root)
        session.onDirtyChange = { [weak self] in self?.owner?.dirtyChanged() }
        session.onNotice = { [weak self] notice in
            guard let self else { return }
            self.owner?.editNotice(notice, from: self)
        }
        session.onTextChange = { [weak self] in self?.bufferChanged() }
        session.onWrote = { [weak self] hash in self?.document?.ownWrite = hash }
        session.requestSave = { [weak self] in self?.save() }
        session.editor.onScroll = { [weak self] metrics in self?.editorScrolled(metrics) }
        session.editor.onSelection = { [weak self] in self?.caretMoved() }
        session.editor.onOpen = { [weak self] url, fragment, newPane in self?.openFromEditor(url, fragment: fragment, newPane: newPane) }
        session.editor.onFocus = { [weak self] in self?.activate() }
        self.session = session
        return session
    }

    /// The buffer goes; its draft stays when it still has changes (the app quits), else it is removed.
    func endSession() {
        guard let session else { return }
        session.editor.clearUndo()
        session.close()
        self.session = nil
        owner?.dirtyChanged()
    }

    /// 不存储: the changes are dropped and the page shows the file as it is on disk.
    func discardChanges() {
        guard let session else { return }
        session.discard()
        endSession()
        if editing {
            editing = false
        }
        render(preserve: true)
    }

    private func bufferChanged() {
        guard kind.isMarkdown else { return }
        outlineWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.editing, let session = self.session else { return }
            let items = SourceOutline.items(session.text)
            if items != self.outline { self.outline = items }
            self.comments.refresh(session.text)
            self.caretMoved()
        }
        outlineWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// The outline marks the heading the caret is under.
    private func caretMoved() {
        guard showsEditor, let session else { return }
        let line = session.editor.caretLine
        let id = outline.last { (SourceOutline.line(of: $0.id) ?? .max) <= line }?.id ?? outline.first?.id
        if id != currentHeading { currentHeading = id }
    }

    private func editorScrolled(_ metrics: ScrollMetrics) {
        guard showsEditor else { return }
        scrollMetricsChanged(metrics, fromEditor: true)
        if let a = session?.editor.anchor() {
            anchor = a
            Session.scheduleSave()
        }
    }

    /// The window's scroll bar moves whichever view shows.
    func scrollToOffset(_ top: Double) {
        if showsEditor { session?.editor.scroll(toOffset: top) } else { web.send(.scrollToOffset(top)) }
    }

    func scrollWheel(_ event: NSEvent) {
        if showsEditor { session?.editor.scrollView.scrollWheel(with: event) } else { web.view.scrollWheel(with: event) }
    }

    private func openFromEditor(_ url: URL, fragment: String?, newPane: Bool) {
        var href = url.absoluteString
        if let fragment, let encoded = fragment.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) { href += "#" + encoded }
        owner?.followLink(href, newWindow: false, newPane: newPane)
    }

    // MARK: Saving

    /// ⌘S. False when nothing was written: a conflict waits, the disk changed (and was merged in), a failure, or a
    /// deleted file whose question is still open.
    @discardableResult
    func save() -> Bool {
        guard let session else { return false }
        guard FileManager.default.fileExists(atPath: session.url.path) else {
            askRecreate()
            return false
        }
        // Gone a moment and back (a checkout): read again, and saved like any other time, against the version
        // that came back, never written over it.
        if gone { document?.folderChanged() }
        if session.banner == .conflict {
            NSSound.beep()
            return false
        }
        return session.save() == .saved
    }

    private func askRecreate() {
        guard let session else { return }
        let folderExists = FileManager.default.fileExists(atPath: session.url.deletingLastPathComponent().path)
        SavePrompt.askGone(session.name, folderExists: folderExists, in: owner?.window) { [weak self] choice in
            switch choice {
            case .recreate: session.save(force: true)
            case .elsewhere: self?.saveElsewhere()
            case .cancel: break
            }
        }
    }

    /// 存储到…, the way out when the file can't be written where it is: the buffer goes to a new file, which then
    /// opens here.
    func saveElsewhere() {
        guard let session else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = session.name
        let folder = session.url.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: folder.path) { panel.directoryURL = folder }
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let target = panel.url, let self, session.write(to: target) else { return }
            session.discard()
            self.endSession()
            self.editing = false
            self.owner?.open(target, in: self)
        }
        if let window = owner?.window {
            panel.beginSheetModal(for: window) { response in MainActor.assumeIsolated { finish(response) } }
        } else {
            finish(panel.runModal())
        }
    }

    // MARK: Banners

    func useDiskVersion() {
        session?.useDisk()
        if !showsEditor { showCurrent() }
    }

    func keepMyVersion() {
        session?.keepMine()
        if !showsEditor && session?.showingDiff != true { showCurrent() }
    }

    /// 合并 (自动刷新 off): the file is read now, and the buffer takes the change as it would have.
    func mergeDiskChange() {
        document?.reload()
    }

    /// 查看差异 / 返回编辑: the disk's (or the draft's) text on the left, the buffer on the right.
    func toggleEditDiff() {
        guard let session else { return }
        session.setShowingDiff(!session.showingDiff)
        if session.showingDiff {
            renderEditDiff()
        } else if editing {
            owner?.window?.makeFirstResponder(session.editor.textView)
        } else {
            render(preserve: false)
        }
    }

    private func renderEditDiff() {
        guard let session, let other = session.diffOther else { return }
        let mine = session.text
        Task {
            let payload = await Task.detached(priority: .userInitiated) { () -> DiffPayload in
                let a = LineDiff.lines(other), b = LineDiff.lines(mine)
                return DiffPayload(layout: .split, old: a.map(String.init), new: b.map(String.init),
                                   rows: LineDiff.aligned(LineDiff.ops(a, b)), toChange: true)
            }.value
            guard self.session === session, session.showingDiff else { return }
            web.send(.renderDiff(payload))
        }
    }

    func restoreDraft() {
        guard let session else { return }
        session.restoreDraft()
        if !editing { startEditing() } else { owner?.window?.makeFirstResponder(session.editor.textView) }
    }

    func dropDraft() {
        guard let session else { return }
        session.dropDraft()
        if !editing && !session.isDirty {
            endSession()
            render(preserve: false)
        } else if editing {
            owner?.window?.makeFirstResponder(session.editor.textView)
        }
    }

    /// A buffer left unsaved last time (the app quit or crashed) is offered back when its file opens.
    private func lookForDraft() {
        guard !checkedDraft, session == nil, canEdit, let document else { return }
        checkedDraft = true
        guard let draft = Drafts.shared.load(document.url.path), draft.text != TextFormat.normalize(document.text) else { return }
        ensureSession()
    }

    // MARK: Format menu

    func formatBold() { if showsEditor { session?.editor.toggleBold() } }
    func formatItalic() { if showsEditor { session?.editor.toggleItalic() } }
    func formatLink() { if showsEditor { session?.editor.insertLink() } }
}

// MARK: - Comments (docs/editing-spec.md §4)

extension Pane {
    /// A comment went into the buffer: the page shows it too when it is what shows.
    func commentsChangedBuffer() {
        if !showsEditor && !showsDiff { render(preserve: true) }
    }

    /// A comment was written to the file from the page.
    func commentsWritten(_ text: String) {
        if !showsDiff { render(preserve: true) }
        if let document { LocalSnapshots.shared.note(document.url, text: document.text) }
    }

    /// ⇧⌘M, the selection's 评论…: in the source view the selection there, else the page's.
    func commentOnSelection() {
        guard comments.available else { return NSSound.beep() }
        if showsEditor, let session {
            let editor = session.editor
            let selection = editor.selection
            let text = editor.text as NSString
            guard selection.length > 0 else { return NSSound.beep() }
            var end = selection.location + selection.length
            if end > selection.location, text.character(at: end - 1) == 0x0A { end -= 1 }
            let line = editor.line(at: max(selection.location, end - 1))
            var rect = editor.textView.firstRect(forCharacterRange: selection, actualRange: nil)
            if let window = editor.textView.window {
                rect = editor.textView.convert(window.convertFromScreen(rect), from: nil)
            }
            composeComment(line: line, quote: text.substring(with: selection), rect: rect, in: editor.textView)
        } else {
            web.send(.commentSelection)
        }
    }

    /// The little box under the selection (from the web page: text, image, or codeblock).
    func composeComment(_ draft: PageMessage.CommentDraft) {
        guard comments.available else { return }
        let host = web.view
        var r = draft.rect
        if !host.isFlipped { r.origin.y = host.bounds.height - r.maxY }
        CommentComposer.show(relativeTo: r, of: host) { [weak self] text in
            self?.comments.add(
                text,
                quote: draft.quote,
                line: draft.endLine,
                kind: draft.kind,
                alt: draft.alt,
                filename: draft.filename,
                disambiguate: draft.disambiguate,
                language: draft.language
            )
        }
    }

    /// The little box under the selection (from the source editor).
    func composeComment(line: Int, quote: String, rect: CGRect, in view: NSView? = nil) {
        guard comments.available else { return }
        let host = view ?? web.view
        var r = rect
        if view == nil && !host.isFlipped { r.origin.y = host.bounds.height - r.maxY }
        CommentComposer.show(relativeTo: r, of: host) { [weak self] text in
            self?.comments.add(text, quote: quote, line: line)
        }
    }
}
