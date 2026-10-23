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
    private(set) var showSource = false
    /// Where the reader is in the open file, as last reported by the page.
    @ObservationIgnored private(set) var anchor: Anchor?
    /// Applied by the first render of the file, for session restore.
    @ObservationIgnored var restoreAnchor: Anchor?
    var outline: [OutlineItem] = []
    var currentHeading: String?
    let search = DocumentSearch()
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

    init() {
        web.pane = self
        search.bridge = web
        web.send(.setKeys(ShortcutStore.shared.readingKeys))
        web.send(.setAutoCopy(Prefs.autoCopy))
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
        let document = DocumentState(url: url)
        document.onChange = { [weak self] change in self?.documentChanged(change) }
        self.document = document
        anchor = nil
        showSource = false
        outline = []
        currentHeading = nil
        pendingFragment = fragment
        pendingReveal = reveal
        annotations = AnnotationStore.list(url.standardizedFileURL.path)
        placedIDs = []
        missingIDs = []
        sendAnnotations()
        document.start()
    }

    /// A folder window with nothing to open.
    func clear() {
        document?.close()
        document = nil
        annotations = []
        outline = []
        currentHeading = nil
    }

    /// The pane is going away: nothing from its file arrives any more.
    func close() {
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
        case .text(let previous, let preserve, let external):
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
        }
    }

    /// `previous` is the text before a change on disk, for the "after reload" setting.
    func render(preserve: Bool, previous: String? = nil) {
        guard let document else { return }
        var payload = RenderPayload(text: document.text, kind: .text, accent: Prefs.documentAccentHex, style: Prefs.pageStyle)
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
        case .markdown where showSource:
            payload.kind = .code
            payload.language = "markdown"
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
        search.refresh()
    }

    /// ⌘R, and the only way to see a change while automatic refresh is off.
    func reload() {
        document?.reload()
    }

    func scrollMetricsChanged(_ metrics: ScrollMetrics) {
        scrollMetrics = metrics
        scroller?.metricsChanged(metrics, from: self)
    }

    func anchorChanged(_ anchor: Anchor) {
        // A diff has no source lines; the position in the document stays for when it comes back.
        guard !showsDiff else { return }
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
        sendAnnotations()
        guard content == .text else { return }
        if let timeline = diffTimeline { timeline.currentChanged() } else if owner?.comparing == true { owner?.refreshComparison() } else { render(preserve: false) }
    }

    func openAsTextAnyway() {
        document?.openAsTextAnyway()
    }

    func toggleSource() {
        guard kind.isMarkdown, content == .text, !showsDiff else { return }
        showSource.toggle()
        render(preserve: true)
    }

    /// Outline clicks: the page glides to the heading.
    func scrollTo(heading id: String) {
        web.send(.scrollToHeading(id: id, smooth: true))
        currentHeading = id
    }

    // MARK: Annotations

    /// Rendered Markdown and plain text can be annotated.
    var annotatable: Bool {
        guard content == .text, !showsDiff else { return false }
        return (kind.isMarkdown && !showSource) || kind == .text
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
