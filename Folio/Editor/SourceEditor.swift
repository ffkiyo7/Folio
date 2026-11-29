import AppKit

extension NSAttributedString.Key {
    /// The SyntaxStyle raw value of a styled run, for spell checking and ⌘-click.
    static let folioSyntax = NSAttributedString.Key("FolioSyntax")
}

/// A changed line next to the line numbers: against git HEAD (or the version opened), and lines an agent just
/// wrote (docs/editing-spec.md §1.4).
enum ChangeMark: Equatable {
    case added, modified, removedBelow
}

/// The source view (docs/editing-spec.md §1.2, Edit board): a TextKit 2 text view in the pane, monospaced with
/// every line the same height, a centered column about 80 characters wide, line numbers and change marks in the
/// margin, Markdown syntax told apart by color and weight only. It knows nothing of files: EditSession owns it and
/// decides what its text is.
final class SourceEditor: NSObject, NSTextViewDelegate, NSTextStorageDelegate, NSTextContentStorageDelegate {
    let scrollView: NSScrollView
    let textView: SourceTextView
    private let gutter: EditorGutter
    /// Markdown gets syntax colors and the typing aids; plain text is edited as it is.
    let markdown: Bool
    /// Where relative paths resolve: the file's folder, then the repository's root.
    let folder: URL
    let root: URL?

    /// After every change to the text, the user's or not.
    var onChange: (() -> Void)?
    var onScroll: ((ScrollMetrics) -> Void)?
    var onSelection: (() -> Void)?
    /// A ⌘-click on a path or link: the file, its fragment, and whether ⌥ asked for a new pane.
    var onOpen: ((URL, String?, Bool) -> Void)?
    /// The text view took the keyboard (a click in it makes its pane the current one).
    var onFocus: (() -> Void)?
    /// A click on the change bar of a line, with the line's rect in the text view.
    var onChangeBar: ((Int, NSRect) -> Void)?
    /// The foldable line the pointer is beside in the margin: its triangle shows.
    var foldHoverLine: Int? { didSet { if foldHoverLine != oldValue { gutter.needsDisplay = true } } }

    private let undo = UndoManager()
    private var fonts: EditorFonts
    /// The UTF-16 offset where each line starts; the first is 0.
    private(set) var lineStarts: [Int] = [0]
    /// The block state at the start of each line, as far as `styledUpTo`.
    private var states: [BlockState] = [.start]
    /// Lines below this haven't been styled yet (a large file is styled in steps after it opens).
    private var styledUpTo = 0
    private var pendingRestyle: Range<Int>?
    private var existsCache: [String: Bool] = [:]
    private var hoverRange: NSTextRange?
    /// A change waits to be reported (see textStorage(_:didProcessEditing:)).
    private var changeReported = false

    var changeMarks: [Int: ChangeMark] = [:] { didSet { gutter.needsDisplay = true } }
    /// Lines an agent changed that haven't been saved or seen since.
    var agentLines: Set<Int> = [] { didSet { gutter.needsDisplay = true } }
    var showsLineNumbers = true { didSet { gutter.needsDisplay = true } }
    /// 专注模式: everything but the caret's paragraph is dimmed.
    var focusMode = false { didSet { updateFocus() } }
    /// 打字机滚动: the caret's line stays in the middle of the view.
    var typewriter = false { didSet { layoutColumn(); centerCaret() } }
    init(text: String, markdown: Bool, fontSize: Double, folder: URL, root: URL?) {
        self.markdown = markdown
        self.folder = folder
        self.root = root
        fonts = EditorFonts(size: fontSize)
        textView = SourceTextView(usingTextLayoutManager: true)
        scrollView = NSScrollView()
        gutter = EditorGutter()
        super.init()
        textView.editor = self
        gutter.editor = self
        configure()
        setText(text)
    }

    private func configure() {
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        scrollView.documentView = textView
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
                                               object: scrollView.contentView)

        let tv = textView
        tv.delegate = self
        tv.textStorage?.delegate = self
        tv.textContentStorage?.delegate = self
        tv.drawsBackground = false
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isAutomaticDataDetectionEnabled = false
        tv.isAutomaticTextCompletionEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.isContinuousSpellCheckingEnabled = Prefs.editorSpellCheck
        tv.smartInsertDeleteEnabled = false
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.lineFragmentPadding = 0
        tv.setAccessibilityLabel("源码")
        tv.addSubview(gutter)
        applyColors()
        focusMode = Prefs.editorFocusMode
        typewriter = Prefs.editorTypewriter
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
        pendingAlign?.cancel()
        previewWork?.cancel()
        undo.removeAllActions()
    }

    func clearUndo() {
        pendingAlign?.cancel()
        pendingAlign = nil
        undo.removeAllActions()
    }

    var text: String { textView.string }

    /// The selection, in UTF-16 units.
    var selection: NSRange { textView.selectedRange() }

    /// The line the caret is on, 0-based.
    var caretLine: Int { line(at: selection.location) }

    /// Replaces everything without an undo step: a new file.
    func setText(_ text: String) {
        pendingAlign?.cancel()
        pendingAlign = nil
        tableCaret = nil
        tableDirty = false
        tracksTables = false
        defer { tracksTables = true }
        textView.string = text
        linesCache = nil
        if !folds.isEmpty { folds = [:]; foldsChanged() }
        undo.removeAllActions()
        rebuildLines()
        restyleAll()
        textView.setSelectedRange(NSRange(location: 0, length: 0))
    }

    // MARK: Style

    /// Body size changed in Settings, or the appearance: everything is drawn again.
    func updateStyle(fontSize: Double) {
        fonts = EditorFonts(size: fontSize)
        applyColors()
        layoutColumn()
        restyleAll()
    }

    func applyColors() {
        let accent = (Prefs.documentAccent ?? AccentOption.current).nsColor
        textView.insertionPointColor = accent
        textView.selectedTextAttributes = [.backgroundColor: accent.withAlphaComponent(0.24)]
        textView.typingAttributes = baseAttributes(hanging: 0, heading: false)
        textView.linkTextAttributes = [:]
        gutter.needsDisplay = true
    }

    private func paragraph(hanging: Double) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = fonts.lineHeight
        p.maximumLineHeight = fonts.lineHeight
        p.headIndent = hanging
        p.lineBreakMode = .byWordWrapping
        p.defaultTabInterval = fonts.charWidth * 4
        p.tabStops = []
        return p
    }

    private func baseAttributes(hanging: Double, heading: Bool) -> [NSAttributedString.Key: Any] {
        [.font: heading ? fonts.bold : fonts.regular, .foregroundColor: NSColor.labelColor,
         .paragraphStyle: paragraph(hanging: hanging), .baselineOffset: fonts.baselineOffset]
    }

    private func attributes(for style: SyntaxStyle, heading: Bool) -> [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [.folioSyntax: style.rawValue]
        switch style {
        case .dim: a[.foregroundColor] = Palette.editorDim; a[.font] = fonts.regular
        case .heading: a[.font] = fonts.bold
        case .bold: a[.font] = fonts.bold
        case .italic: a[.font] = heading ? fonts.boldItalic : fonts.italic
        case .boldItalic: a[.font] = fonts.boldItalic
        case .code, .string: a[.foregroundColor] = Palette.editorCode
        case .keyword: a[.foregroundColor] = Palette.editorKeyword
        case .type: a[.foregroundColor] = Palette.editorType
        case .linkText: a[.foregroundColor] = (Prefs.documentAccent ?? AccentOption.current).nsColor
        case .path: break
        case .missingPath:
            a[.underlineStyle] = NSUnderlineStyle([.single, .patternDot]).rawValue
            a[.underlineColor] = Palette.warning
            a[.toolTip] = "找不到这个文件"
        case .comment: a[.foregroundColor] = Palette.editorDim; a[.font] = fonts.regular
        }
        return a
    }

    // MARK: Lines

    var lineCount: Int { lineStarts.count }

    /// The line holding UTF-16 offset `location`.
    func line(at location: Int) -> Int {
        var lo = 0, hi = lineStarts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lineStarts[mid] <= location { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// A line's range, without its line break.
    func range(ofLine n: Int) -> NSRange {
        let length = (textView.string as NSString).length
        let start = lineStarts[min(max(n, 0), lineStarts.count - 1)]
        let end = n + 1 < lineStarts.count ? lineStarts[n + 1] - 1 : length
        return NSRange(location: start, length: max(0, end - start))
    }

    private func rebuildLines() {
        lineStarts = Self.lineStarts(textView.string as NSString, from: 0, to: (textView.string as NSString).length, first: 0)
        states = Array(repeating: .normal, count: lineStarts.count)
        states[0] = .start
        styledUpTo = 0
    }

    /// Line starts after `first` for line breaks in `from..<to`.
    private static func lineStarts(_ text: NSString, from: Int, to: Int, first: Int) -> [Int] {
        var starts = [first]
        guard to > from else { return starts }
        let count = to - from
        var buffer = [unichar](repeating: 0, count: count)
        text.getCharacters(&buffer, range: NSRange(location: from, length: count))
        for (i, c) in buffer.enumerated() where c == 0x0A { starts.append(from + i + 1) }
        return starts
    }

    /// Keeps the line table in step with an edit: `edited` is in the new text, `delta` the change in length.
    /// Returns the new lines the edit touched.
    private func updateLines(edited: NSRange, delta: Int) -> Range<Int> {
        let text = textView.string as NSString
        let oldEnd = edited.location + edited.length - delta
        let first = line(at: edited.location)
        // Old lines whose break was inside the edited range are gone; the ones after it move.
        var after = first + 1
        while after < lineStarts.count && lineStarts[after] <= oldEnd { after += 1 }
        let fresh = Self.lineStarts(text, from: lineStarts[first], to: edited.location + edited.length, first: lineStarts[first])
        let tail = lineStarts[after...].map { $0 + delta }
        let oldStates = states
        lineStarts = Array(lineStarts[..<first]) + fresh + tail
        var newStates = Array(oldStates[..<first])
        newStates += Array(repeating: BlockState.normal, count: fresh.count)
        newStates += oldStates[min(after, oldStates.count)...]
        if first < newStates.count { newStates[first] = oldStates[first] }
        states = newStates
        let lineDelta = fresh.count - (after - first)
        if styledUpTo > first { styledUpTo = max(first, styledUpTo + lineDelta) }
        if !agentLines.isEmpty {
            agentLines = Set(agentLines.compactMap { n in n < first ? n : n >= after ? n + lineDelta : nil })
        }
        if !folds.isEmpty {
            // A fold the edit touches opens; the ones below it move with their lines.
            var moved: [Int: Range<Int>] = [:]
            for (head, hidden) in folds {
                if hidden.upperBound <= first { moved[head] = hidden }
                else if head >= after { moved[head + lineDelta] = (hidden.lowerBound + lineDelta)..<(hidden.upperBound + lineDelta) }
            }
            if moved != folds { folds = moved; foldsChanged() }
        }
        return first..<(first + fresh.count)
    }

    // MARK: Styling

    private func restyleAll() {
        styledUpTo = 0
        states = Array(repeating: .normal, count: lineStarts.count)
        states[0] = .start
        if lineStarts.count <= 4000 {
            restyle(from: 0, through: lineStarts.count - 1, settle: false)
        } else {
            styleNextChunk()
        }
    }

    /// Large files: 2,000 lines per run-loop turn, top down, so the window opens at once.
    private func styleNextChunk() {
        guard styledUpTo < lineStarts.count else { return }
        let end = min(lineStarts.count - 1, styledUpTo + 2000)
        restyle(from: styledUpTo, through: end, settle: false)
        DispatchQueue.main.async { [weak self] in self?.styleNextChunk() }
    }

    /// Styles lines `from...through`, and with `settle` goes on while the block state differs from before.
    private func restyle(from: Int, through: Int, settle: Bool) {
        guard let storage = textView.textStorage, !lineStarts.isEmpty else { return }
        let text = storage.string as NSString
        let check = existsCheck()
        storage.beginEditing()
        var n = max(0, from)
        while n < lineStarts.count {
            let lineRange = range(ofLine: n)
            let withBreak = NSRange(location: lineRange.location,
                                    length: (n + 1 < lineStarts.count ? lineStarts[n + 1] : text.length) - lineRange.location)
            let line = text.substring(with: lineRange)
            let state = n < states.count ? states[n] : .normal
            let (syntax, next): (LineSyntax, BlockState)
            if markdown {
                (syntax, next) = MarkdownSyntax.line(line, state: state, exists: check)
            } else {
                (syntax, next) = (LineSyntax(), .normal)
            }
            let hanging = syntax.hanging > 0 ? width(of: (line as NSString).substring(to: min(syntax.hanging, lineRange.length))) : 0
            storage.setAttributes(baseAttributes(hanging: hanging, heading: syntax.heading), range: withBreak)
            for span in syntax.spans {
                let r = NSRange(location: lineRange.location + span.range.location, length: span.range.length)
                guard NSMaxRange(r) <= NSMaxRange(lineRange) else { continue }
                storage.addAttributes(attributes(for: span.style, heading: syntax.heading), range: r)
            }
            let changed = n + 1 < states.count && states[n + 1] != next
            if n + 1 < states.count { states[n + 1] = next }
            styledUpTo = max(styledUpTo, n + 1)
            n += 1
            if n > through && !(settle && changed) { break }
        }
        storage.endEditing()
    }

    private func width(of prefix: String) -> Double {
        var w = 0.0
        for c in prefix { w += c == "\t" ? fonts.charWidth * 4 : fonts.charWidth }
        return w
    }

    /// Whether a written relative path names a file, cached for the session.
    private func existsCheck() -> (String) -> Bool {
        { [weak self] path in
            guard let self else { return true }
            if let known = existsCache[path] { return known }
            let found = PathLinks.resolve(path, folder: folder, root: root) != nil
            existsCache[path] = found
            return found
        }
    }

    /// Files may have appeared or gone: paths are checked again on the next styling.
    func forgetPaths() {
        existsCache = [:]
    }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters), !lineStarts.isEmpty else { return }
        linesCache = nil
        noteTableEdit(textStorage.string as NSString, at: editedRange.location)
        // Undo and redo change the text without textDidChange: they are reported a moment later.
        if !changeReported {
            changeReported = true
            DispatchQueue.main.async { [weak self] in
                guard let self, self.changeReported else { return }
                self.changeReported = false
                self.onChange?()
            }
        }
        let lines = updateLines(edited: editedRange, delta: delta)
        let pending = pendingRestyle.map { min($0.lowerBound, lines.lowerBound)..<max($0.upperBound, lines.upperBound) } ?? lines
        if textView.hasMarkedText() {
            pendingRestyle = pending
        } else {
            pendingRestyle = nil
            // Attributes change after the edit has been processed, not during it.
            DispatchQueue.main.async { [weak self] in
                guard let self, pending.lowerBound < self.lineStarts.count else { return }
                self.restyle(from: pending.lowerBound, through: min(pending.upperBound, self.lineStarts.count) - 1, settle: true)
            }
        }
    }

    // MARK: Text delegate

    func textDidChange(_ notification: Notification) {
        if let pending = pendingRestyle, !textView.hasMarkedText() {
            pendingRestyle = nil
            restyle(from: pending.lowerBound, through: min(pending.upperBound, lineStarts.count) - 1, settle: true)
        }
        gutter.needsDisplay = true
        changeReported = false
        if focusMode {
            // The dimmed ranges were for the text before the change.
            focusedLines = nil
            updateFocus()
        }
        onChange?()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        gutter.needsDisplay = true
        if hiddenLines.contains(caretLine), let head = folds.first(where: { $0.value.contains(caretLine) })?.key {
            folds[head] = nil
            foldsChanged()
        }
        leftTable()
        updateFocus()
        centerCaret()
        onSelection?()
    }

    // MARK: Folding

    /// Folded lines by the line whose triangle folded them.
    private(set) var folds: [Int: Range<Int>] = [:]
    private var hiddenLines = IndexSet()

    private var linesCache: [String]?

    private func lines() -> [String] {
        if let linesCache { return linesCache }
        let lines = textView.string.components(separatedBy: "\n")
        linesCache = lines
        return lines
    }

    func canFold(_ line: Int) -> Bool { markdown && Folding.range(lines(), at: line) != nil }

    /// A click on the triangle beside `line`.
    func toggleFold(_ line: Int) {
        if folds[line] != nil {
            folds[line] = nil
        } else if markdown, let r = Folding.range(lines(), at: line) {
            folds[line] = r
            // The caret doesn't stay in what is hidden.
            if r.contains(caretLine) { textView.setSelectedRange(NSRange(location: lineStarts[line], length: 0)) }
        } else {
            return
        }
        foldsChanged()
    }

    func unfoldAll() {
        guard !folds.isEmpty else { return }
        folds = [:]
        foldsChanged()
    }

    private func foldsChanged() {
        var hidden = IndexSet()
        for r in folds.values { hidden.insert(integersIn: r) }
        hiddenLines = hidden
        if let tlm = textView.textLayoutManager {
            tlm.invalidateLayout(for: tlm.documentRange)
            tlm.textViewportLayoutController.layoutViewport()
        }
        textView.needsDisplay = true
        gutter.needsDisplay = true
    }

    func isFolded(_ line: Int) -> Bool { folds[line] != nil }
    func isHidden(_ line: Int) -> Bool { hiddenLines.contains(line) }

    func textContentManager(_ textContentManager: NSTextContentManager, shouldEnumerate textElement: NSTextElement,
                            options: NSTextContentManager.EnumerationOptions = []) -> Bool {
        guard !hiddenLines.isEmpty, let range = textElement.elementRange, let cs = textView.textContentStorage else { return true }
        return !hiddenLines.contains(line(at: cs.offset(from: cs.documentRange.location, to: range.location)))
    }

    // MARK: Focus and typewriter

    private var dimmed: [NSTextRange] = []
    private var focusedLines: Range<Int>?

    /// The paragraph around the caret: the lines up to the blank ones on either side.
    private func paragraphLines() -> Range<Int> {
        let text = textView.string as NSString
        let n = caretLine
        func blank(_ i: Int) -> Bool { text.substring(with: range(ofLine: i)).trimmingCharacters(in: .whitespaces).isEmpty }
        var a = n, b = n
        if !blank(n) {
            while a > 0 && !blank(a - 1) { a -= 1 }
            while b + 1 < lineStarts.count && !blank(b + 1) { b += 1 }
        }
        return a..<(b + 1)
    }

    private func updateFocus() {
        guard let tlm = textView.textLayoutManager else { return }
        let lines: Range<Int>? = focusMode ? paragraphLines() : nil
        guard lines != focusedLines || (lines == nil && !dimmed.isEmpty) else { return }
        focusedLines = lines
        for r in dimmed { tlm.removeRenderingAttribute(.foregroundColor, for: r) }
        dimmed = []
        guard let lines else { return }
        let length = (textView.string as NSString).length
        let start = lineStarts[lines.lowerBound]
        let end = lines.upperBound < lineStarts.count ? lineStarts[lines.upperBound] : length
        for r in [NSRange(location: 0, length: start), NSRange(location: end, length: length - end)] where r.length > 0 {
            guard let tr = textRange(r) else { continue }
            tlm.addRenderingAttribute(.foregroundColor, value: Palette.editorFaint, for: tr)
            dimmed.append(tr)
        }
    }

    private func centerCaret() {
        guard typewriter, let y = y(ofLine: caretLine) else { return }
        let clip = scrollView.contentView
        let target = max(0, y + textView.textContainerOrigin.y + lineHeight / 2 - clip.bounds.height / 2)
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: target))
        scrollView.reflectScrolledClipView(clip)
    }

    /// Where the caret was in a table, and whether that table was edited by typing in it. Only an edited table is
    /// lined up when the caret leaves it (D11): never one the caret only passed through, and never for a change
    /// that didn't come from the keyboard (a change on disk taken in, a comment written, undo and redo).
    private var tableCaret: Int?
    private var tableDirty = false
    /// Off while the buffer is replaced or a table is being lined up.
    private var tracksTables = true
    private var pendingAlign: DispatchWorkItem?

    private func noteTableEdit(_ text: NSString, at location: Int) {
        guard markdown, tracksTables, !undo.isUndoing, !undo.isRedoing else { return }
        pendingAlign?.cancel()
        pendingAlign = nil
        let pos = min(location, text.length)
        if MarkdownTable.table(text, at: pos) != nil {
            tableCaret = pos
            tableDirty = true
        }
    }

    private func leftTable() {
        guard markdown, !textView.hasMarkedText() else { return }
        let text = textView.string as NSString
        let caret = selection.location
        if let was = tableCaret, was <= text.length, let table = MarkdownTable.table(text, at: was),
           !(caret >= table.range.location && caret <= NSMaxRange(table.range)) {
            let shouldAlign = tableDirty && tracksTables && Prefs.editorAlignTables
            tableCaret = nil
            tableDirty = false
            if shouldAlign {
                pendingAlign?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.pendingAlign = nil
                    let current = self.textView.string as NSString
                    guard was <= current.length,
                          let edit = MarkdownTable.align(current, at: was, selection: self.selection) else { return }
                    self.tracksTables = false
                    self.apply(edit, actionName: "对齐表格", scroll: false)
                    self.tracksTables = true
                }
                pendingAlign = work
                // Not from inside the selection change itself: the edit moves the selection again.
                DispatchQueue.main.async(execute: work)
            }
        }
        if MarkdownTable.table(text, at: caret) != nil {
            tableCaret = caret
        } else {
            tableCaret = nil
            tableDirty = false
        }
    }

    func undoManager(for view: NSTextView) -> UndoManager? { undo }

    func textView(_ textView: NSTextView, shouldSetSpellingState value: Int, range: NSRange) -> Int {
        guard let storage = textView.textStorage, range.location < storage.length else { return value }
        if let raw = storage.attribute(.folioSyntax, at: range.location, effectiveRange: nil) as? Int,
           let style = SyntaxStyle(rawValue: raw), style != .bold, style != .italic, style != .boldItalic, style != .heading {
            return 0
        }
        if markdown, MarkdownEditing.inFence(storage.string as NSString, before: range.location) { return 0 }
        return TextStats.skipsSpelling((storage.string as NSString).substring(with: range)) ? 0 : value
    }

    // MARK: Edits

    /// One undoable step.
    func apply(_ edit: TextEdit, actionName: String? = nil, scroll: Bool = true) {
        guard textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        textView.breakUndoCoalescing()
        textView.textStorage?.replaceCharacters(in: edit.range, with: NSAttributedString(string: edit.replacement,
                                                                                         attributes: textView.typingAttributes))
        textView.didChangeText()
        textView.breakUndoCoalescing()
        if let actionName { undo.setActionName(actionName) }
        let length = (textView.string as NSString).length
        let sel = NSRange(location: min(edit.selection.location, length),
                          length: min(edit.selection.length, length - min(edit.selection.location, length)))
        textView.setSelectedRange(sel)
        if scroll { textView.scrollRangeToVisible(sel) }
    }

    /// The buffer becomes `new` in one undoable step (a change on disk merged in), with the caret kept on its line.
    func replaceAll(with new: String, actionName: String) {
        pendingAlign?.cancel()
        pendingAlign = nil
        tableCaret = nil
        tableDirty = false
        // The edit and the selection it moves aren't typing: no table is marked edited, none is lined up.
        tracksTables = false
        defer { tracksTables = true }
        let old = textView.string as NSString
        let other = new as NSString
        guard old as String != new else { return }
        // Only the part that differs is replaced, so the rest keeps its layout.
        var prefix = 0
        let limit = min(old.length, other.length)
        while prefix < limit && old.character(at: prefix) == other.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < limit - prefix && old.character(at: old.length - 1 - suffix) == other.character(at: other.length - 1 - suffix) {
            suffix += 1
        }
        let range = NSRange(location: prefix, length: old.length - prefix - suffix)
        let replacement = other.substring(with: NSRange(location: prefix, length: other.length - prefix - suffix))

        let caretLine = self.caretLine
        let column = selection.location - lineStarts[caretLine]
        let visible = anchor()
        let mapped = Self.mapLine(caretLine, from: old as String, to: new)

        if textView.shouldChangeText(in: range, replacementString: replacement) {
            textView.breakUndoCoalescing()
            textView.textStorage?.replaceCharacters(in: range, with: NSAttributedString(string: replacement, attributes: textView.typingAttributes))
            textView.didChangeText()
            textView.breakUndoCoalescing()
            undo.setActionName(actionName)
        }
        let lineRange = self.range(ofLine: min(mapped, lineStarts.count - 1))
        textView.setSelectedRange(NSRange(location: lineRange.location + min(column, lineRange.length), length: 0))
        if let visible { scroll(toLine: Self.mapLine(visible.line, from: old as String, to: new), delta: visible.delta) }
    }

    /// Where line `n` of `old` is in `new`: the same line if it is still there, else the nearest one kept above it.
    nonisolated static func mapLine(_ n: Int, from old: String, to new: String) -> Int {
        var best = 0
        for op in LineDiff.ops(LineDiff.lines(old), LineDiff.lines(new)) {
            if case .same(let i, let j) = op {
                if i == n { return j }
                if i < n { best = j + (n - i) } else { break }
            }
        }
        return best
    }

    // MARK: Typing aids (SourceTextView calls these)

    func newline() -> Bool {
        guard markdown else { return false }
        let text = textView.string as NSString
        if let edit = MarkdownTable.newline(text, selection: selection) {
            apply(edit, actionName: "新加一行")
            return true
        }
        guard let edit = MarkdownEditing.newline(text, selection: selection) else { return false }
        apply(edit)
        return true
    }

    func tab(outdent: Bool) -> Bool {
        if markdown, let edit = MarkdownTable.tab(textView.string as NSString, selection: selection, back: outdent) {
            apply(edit)
            return true
        }
        let unit = MarkdownEditing.indentUnit(textView.string)
        guard let edit = MarkdownEditing.indent(textView.string as NSString, selection: selection, outdent: outdent, unit: unit) else {
            return outdent
        }
        apply(edit)
        return true
    }

    func typed(_ string: String) -> Bool {
        guard markdown, !textView.hasMarkedText() else { return false }
        let text = textView.string as NSString
        if let edit = MarkdownEditing.wrap(text, selection: selection, typed: string)
            ?? MarkdownEditing.autoPair(text, selection: selection, typed: string) {
            apply(edit)
            return true
        }
        return false
    }

    func paste(_ string: String) -> Bool {
        guard markdown, let edit = MarkdownEditing.pasteLink(textView.string as NSString, selection: selection, pasted: string) else {
            return false
        }
        apply(edit, actionName: "粘贴链接")
        return true
    }

    func toggleBold() { format(MarkdownEditing.toggle(textView.string as NSString, selection: selection, marker: "**"), "粗体") }
    func toggleItalic() { format(MarkdownEditing.toggle(textView.string as NSString, selection: selection, marker: "*"), "斜体") }
    func insertLink() { format(MarkdownEditing.link(textView.string as NSString, selection: selection), "链接") }

    private func format(_ edit: TextEdit, _ name: String) {
        guard markdown else { return NSSound.beep() }
        apply(edit, actionName: name)
    }

    func moveLines(up: Bool) -> Bool {
        guard let edit = MarkdownEditing.moveLines(textView.string as NSString, selection: selection, up: up) else { return false }
        apply(edit, actionName: up ? "上移行" : "下移行")
        return true
    }

    /// Files dropped on the text: a relative link to each at the drop point.
    func insertLinks(to urls: [URL], at location: Int) {
        let links = urls.map { url -> String in
            let name = url.lastPathComponent
            return "[\(name)](\(PathLinks.relative(from: folder, to: url)))"
        }
        let joined = links.joined(separator: urls.count > 1 ? "\n" : "")
        let at = NSRange(location: min(location, (textView.string as NSString).length), length: 0)
        apply(TextEdit(range: at, replacement: joined, selection: NSRange(location: at.location + joined.utf16.count, length: 0)),
              actionName: "插入链接")
        forgetPaths()
    }

    // MARK: Completion (LinkCompletion)

    /// The repository's files, read once when a link is first being typed.
    private var completionFiles: [URL]?
    private var loadingFiles = false

    private func completionContext() -> (LinkCompletion.Context, NSRange)? {
        guard markdown, selection.length == 0, !textView.hasMarkedText() else { return nil }
        let lineRange = range(ofLine: caretLine)
        let line = (textView.string as NSString).substring(with: lineRange) as NSString
        guard let (context, r) = LinkCompletion.context(line, caret: selection.location - lineRange.location) else { return nil }
        return (context, NSRange(location: lineRange.location + r.location, length: r.length))
    }

    /// What the system completion list replaces.
    var completionRange: NSRange? { completionContext()?.1 }

    func completions() -> [String] {
        guard let (context, _) = completionContext() else { return [] }
        switch context {
        case .language(let prefix):
            return LinkCompletion.languages(prefix)
        case .path(let typed):
            guard let files = completionFiles else { loadFiles(); return [] }
            return LinkCompletion.paths(typed, files: files, folder: folder)
        case .heading(let path, let prefix):
            let url = path.isEmpty ? nil : PathLinks.resolve(path, folder: folder, root: root)
            let text = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? (path.isEmpty ? textView.string : "")
            return LinkCompletion.anchors(text).filter { $0.hasPrefix(prefix.lowercased()) }
        }
    }

    private func loadFiles() {
        guard !loadingFiles else { return }
        loadingFiles = true
        let base = root ?? folder
        Task { [weak self] in
            let files = await Task.detached(priority: .userInitiated) {
                FileIndex.files(in: base, limit: 20_000).map(\.url)
            }.value
            guard let self else { return }
            self.completionFiles = files
            self.offerCompletion()
        }
    }

    /// After a character was typed: the list opens (or follows) while a link, an anchor or a fence is typed.
    func offerCompletion() {
        guard completionContext() != nil, !completions().isEmpty else { return }
        DispatchQueue.main.async { [weak self] in self?.textView.complete(nil) }
    }

    func textView(_ textView: NSTextView, completions words: [String], forPartialWordRange charRange: NSRange,
                  indexOfSelectedItem index: UnsafeMutablePointer<Int>?) -> [String] {
        guard completionContext() != nil else { return words }
        index?.pointee = 0
        return completions()
    }

    // MARK: Paths

    /// What a ⌘-click at `location` opens.
    func target(at location: Int) -> (url: URL, fragment: String?, range: NSRange)? {
        let n = line(at: location)
        let lineRange = range(ofLine: n)
        let line = (textView.string as NSString).substring(with: lineRange) as NSString
        guard let written = PathLinks.target(in: line, at: location - lineRange.location),
              let url = PathLinks.resolve(written, folder: folder, root: root) else { return nil }
        let r = line.range(of: written)
        return (url, PathLinks.fragment(written), NSRange(location: lineRange.location + r.location, length: r.length))
    }

    func open(at location: Int, newPane: Bool) -> Bool {
        guard let target = target(at: location) else { return false }
        onOpen?(target.url, target.fragment, newPane)
        return true
    }

    /// ⌘ held over a path: it is underlined in the accent, like a link.
    func hover(at location: Int?) {
        guard let tlm = textView.textLayoutManager else { return }
        if let hoverRange {
            tlm.removeRenderingAttribute(.underlineStyle, for: hoverRange)
            tlm.removeRenderingAttribute(.foregroundColor, for: hoverRange)
            self.hoverRange = nil
        }
        guard let location, let target = target(at: location), let range = textRange(target.range) else {
            NSCursor.iBeam.set()
            return
        }
        tlm.addRenderingAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, for: range)
        tlm.addRenderingAttribute(.foregroundColor, value: (Prefs.documentAccent ?? AccentOption.current).nsColor, for: range)
        hoverRange = range
        NSCursor.pointingHand.set()
    }

    // MARK: Hover preview (LinkPreview)

    private var previewWork: DispatchWorkItem?
    private var previewRange: NSRange?

    /// The pointer rests at `location` (nil: it left the text): after a moment over a link to a text file, the
    /// start of that file shows.
    func previewHover(at location: Int?) {
        guard let location, let target = target(at: location),
              FileKind(url: target.url).isMarkdown || FileKind(url: target.url) == .text else {
            previewWork?.cancel()
            if previewRange != nil { LinkPreview.close() }
            previewRange = nil
            return
        }
        guard target.range != previewRange else { return }
        previewWork?.cancel()
        LinkPreview.close()
        previewRange = target.range
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.previewRange == target.range, let window = self.textView.window else { return }
            let screen = self.textView.firstRect(forCharacterRange: target.range, actualRange: nil)
            let rect = self.textView.convert(window.convertFromScreen(screen), from: nil)
            LinkPreview.show(target.url, fragment: target.fragment, relativeTo: rect, of: self.textView)
        }
        previewWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// Lines an agent just wrote are tinted for two seconds; the mark beside them stays until they are saved.
    func flash(lines: [Range<Int>]) {
        guard let tlm = textView.textLayoutManager, !lines.isEmpty else { return }
        var ranges: [NSTextRange] = []
        for r in lines where r.lowerBound < lineStarts.count {
            let start = lineStarts[r.lowerBound]
            let endLine = min(r.upperBound, lineStarts.count) - 1
            let end = NSMaxRange(range(ofLine: endLine))
            if let tr = textRange(NSRange(location: start, length: end - start)) { ranges.append(tr) }
            agentLines.formUnion(r.lowerBound..<min(r.upperBound, lineStarts.count))
        }
        for r in ranges { tlm.addRenderingAttribute(.backgroundColor, value: Palette.agentWash, for: r) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            for r in ranges { tlm.removeRenderingAttribute(.backgroundColor, for: r) }
        }
    }

    func textRange(_ r: NSRange) -> NSTextRange? {
        guard let cs = textView.textContentStorage,
              let start = cs.location(cs.documentRange.location, offsetBy: r.location),
              let end = cs.location(start, offsetBy: r.length) else { return nil }
        return NSTextRange(location: start, end: end)
    }

    // MARK: Layout and scrolling

    static let gutterWidth: Double = 66

    /// The text column: about 80 characters wide, centered with the line numbers beside it; narrower windows
    /// get what fits.
    func layoutColumn() {
        let width = textView.bounds.width
        guard width > 0 else { return }
        let gutterWidth = Self.gutterWidth
        let column = min((80 * fonts.charWidth).rounded(.up) + 2, max(160, width - gutterWidth - 24))
        let left = max(4, ((width - gutterWidth - column) / 2).rounded()) + gutterWidth
        if textView.textContainerInset != NSSize(width: left, height: 8) {
            textView.textContainerInset = NSSize(width: left, height: 8)
        }
        let bottom = typewriter ? max(0, scrollView.bounds.height / 2 - lineHeight) : 0
        if scrollView.contentInsets.bottom != bottom {
            scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottom, right: 0)
        }
        if (textView.textContainer?.size.width).map(Double.init) != column {
            textView.textContainer?.size = NSSize(width: column, height: CGFloat.greatestFiniteMagnitude)
        }
        let frame = NSRect(x: left - gutterWidth, y: 0, width: gutterWidth, height: max(textView.bounds.height, scrollView.bounds.height))
        if gutter.frame != frame { gutter.frame = frame }
    }

    @objc private func scrolled() {
        onScroll?(metrics)
    }

    var metrics: ScrollMetrics {
        let clip = scrollView.contentView.bounds
        return ScrollMetrics(top: clip.minY, height: textView.frame.height, view: clip.height)
    }

    func scroll(toOffset top: Double) {
        let maxTop = max(0, textView.frame.height - scrollView.contentView.bounds.height)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, top), maxTop)))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// The top of line `n` in the text view, laid out down to it.
    func y(ofLine n: Int) -> Double? {
        guard let tlm = textView.textLayoutManager, let cs = textView.textContentStorage, n < lineStarts.count,
              let location = cs.location(cs.documentRange.location, offsetBy: lineStarts[n]),
              let range = NSTextRange(location: cs.documentRange.location, end: location) else { return nil }
        tlm.ensureLayout(for: range)
        guard let fragment = tlm.textLayoutFragment(for: location) else {
            // The empty last line after a final line break.
            return textView.frame.height - fonts.lineHeight - textView.textContainerInset.height
        }
        return fragment.layoutFragmentFrame.minY + textView.textContainerOrigin.y
    }

    /// The first line showing, and how far its top is below the top of the view (as the page reports it).
    func anchor() -> ReaderModel.Anchor? {
        guard let tlm = textView.textLayoutManager, let cs = textView.textContentStorage else { return nil }
        let top = scrollView.contentView.bounds.minY
        let point = CGPoint(x: 1, y: max(0, top - textView.textContainerOrigin.y + 1))
        guard let fragment = tlm.textLayoutFragment(for: point) else { return nil }
        let offset = cs.offset(from: cs.documentRange.location, to: fragment.rangeInElement.location)
        return ReaderModel.Anchor(line: line(at: offset), delta: fragment.layoutFragmentFrame.minY + textView.textContainerOrigin.y - top)
    }

    /// The caret's line and where it is on screen, when it is showing; else the first line showing.
    func readingAnchor() -> ReaderModel.Anchor? {
        let caret = caretLine
        if let y = y(ofLine: caret) {
            let top = scrollView.contentView.bounds.minY
            let delta = y - top
            if delta >= 0 && delta < scrollView.contentView.bounds.height - fonts.lineHeight { return .init(line: caret, delta: delta) }
        }
        return anchor()
    }

    /// Puts line `n` `delta` points below the top of the view.
    func scroll(toLine n: Int, delta: Double) {
        layoutColumn()
        guard let y = y(ofLine: min(max(0, n), lineStarts.count - 1)) else { return }
        scroll(toOffset: y - delta)
    }

    /// The caret goes to the start of line `n`, which scrolls into view (outline clicks, switching from the page).
    func moveCaret(toLine n: Int, delta: Double? = nil) {
        let n = min(max(0, n), lineStarts.count - 1)
        textView.setSelectedRange(NSRange(location: lineStarts[n], length: 0))
        if let delta {
            scroll(toLine: n, delta: delta)
        } else if let y = y(ofLine: n) {
            let clip = scrollView.contentView.bounds
            if y < clip.minY || y > clip.maxY - fonts.lineHeight * 2 { scroll(toOffset: y - 16) }
        }
    }

    // MARK: Find

    func find(_ action: NSTextFinder.Action) {
        let item = NSMenuItem()
        item.tag = action.rawValue
        textView.performTextFinderAction(item)
    }

    // MARK: Drawing support for the gutter

    var lineHeight: Double { fonts.lineHeight }
    var numberFont: NSFont { fonts.numbers }
}

/// The fonts of the source view: SF Mono (CJK falls back to PingFang), one size below the body text, every line
/// 1.6 times as tall.
struct EditorFonts {
    let regular: NSFont
    let bold: NSFont
    let italic: NSFont
    let boldItalic: NSFont
    let numbers: NSFont
    let charWidth: Double
    let lineHeight: Double
    let baselineOffset: Double

    init(size body: Double) {
        // 13.5 pt beside a 15 pt body (Main board).
        let size = max(10, (body * 0.9 * 2).rounded() / 2)
        regular = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        bold = NSFont.monospacedSystemFont(ofSize: size, weight: .bold)
        let fm = NSFontManager.shared
        italic = fm.convert(regular, toHaveTrait: .italicFontMask)
        boldItalic = fm.convert(bold, toHaveTrait: .italicFontMask)
        numbers = NSFont.monospacedDigitSystemFont(ofSize: (size * 0.85).rounded(), weight: .regular)
        charWidth = ("0" as NSString).size(withAttributes: [.font: regular]).width
        lineHeight = (size * 1.6).rounded()
        let natural = regular.ascender - regular.descender
        baselineOffset = ((lineHeight - natural) / 2).rounded(.down)
    }
}

/// The text view itself: the typing aids, ⌘-click on paths, files dropped in as links.
extension SourceEditor {
    /// Line breaks come into the buffer as "\n" only, whether typed, pasted or dropped (a CRLF line copied from
    /// another editor would be saved as "\r\r\n").
    nonisolated static func normalizeBreaks(_ s: String) -> String {
        guard s.contains(where: { $0 == "\r" || $0 == "\r\n" || $0 == "\u{2028}" || $0 == "\u{2029}" }) else { return s }
        return s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{2029}", with: "\n")
    }
}

final class SourceTextView: NSTextView {
    weak var editor: SourceEditor?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { editor?.onFocus?() }
        return became
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        editor?.layoutColumn()
    }

    override func insertNewline(_ sender: Any?) {
        if editor?.newline() != true { super.insertNewline(sender) }
    }

    override func insertTab(_ sender: Any?) {
        if editor?.tab(outdent: false) != true { super.insertTab(sender) }
    }

    override func insertBacktab(_ sender: Any?) {
        _ = editor?.tab(outdent: true)
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        var string = string
        if let s = string as? String {
            string = SourceEditor.normalizeBreaks(s)
        } else if let a = string as? NSAttributedString, SourceEditor.normalizeBreaks(a.string) != a.string {
            string = SourceEditor.normalizeBreaks(a.string)
        }
        if let s = string as? String, s.utf16.count == 1, replacementRange.location == NSNotFound, editor?.typed(s) == true {
            editor?.offerCompletion()
            return
        }
        super.insertText(string, replacementRange: replacementRange)
        if let s = string as? String, s.utf16.count == 1, replacementRange.location == NSNotFound { editor?.offerCompletion() }
    }

    override var rangeForUserCompletion: NSRange {
        editor?.completionRange ?? super.rangeForUserCompletion
    }

    override func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        if let s = pasteboard.string(forType: .string), editor?.paste(SourceEditor.normalizeBreaks(s)) == true { return }
        if editor?.markdown == true, let md = RichPaste.markdown(from: pasteboard) {
            insertText(md, replacementRange: selectedRange())
            return
        }
        pasteAsPlainText(sender)
    }

    /// ⌥⇧⌘V, and any paste that isn't converted: the plain text only.
    override func pasteAsPlainText(_ sender: Any?) {
        guard let s = NSPasteboard.general.string(forType: .string) else { return super.paste(sender) }
        insertText(s, replacementRange: selectedRange())
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .control, .shift, .option]) == .option {
            if event.keyCode == 126, editor?.moveLines(up: true) == true { return }
            if event.keyCode == 125, editor?.moveLines(up: false) == true { return }
        }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let editor, point.x >= textContainerOrigin.x - 18, point.x < textContainerOrigin.x - 4 {
            let line = editor.line(at: characterIndexForInsertion(at: NSPoint(x: textContainerOrigin.x + 1, y: point.y)))
            if editor.isFolded(line) || editor.canFold(line) {
                editor.toggleFold(line)
                return
            }
        }
        if let editor, point.x < textContainerOrigin.x - SourceEditor.gutterWidth + 10, point.x >= textContainerOrigin.x - SourceEditor.gutterWidth - 4 {
            let index = characterIndexForInsertion(at: NSPoint(x: textContainerOrigin.x + 1, y: point.y))
            let line = editor.line(at: index)
            if editor.changeMarks[line] != nil || editor.agentLines.contains(line) {
                let y = editor.y(ofLine: line) ?? Double(point.y)
                editor.onChangeBar?(line, NSRect(x: textContainerOrigin.x - SourceEditor.gutterWidth, y: y + textContainerOrigin.y,
                                                 width: 4, height: editor.lineHeight))
                return
            }
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) {
            let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
            if editor?.open(at: index, newPane: flags.contains(.option)) == true { return }
        }
        super.mouseDown(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        hover(event)
        guard let editor else { return }
        let point = convert(event.locationInWindow, from: nil)
        if point.x >= textContainerOrigin.x - SourceEditor.gutterWidth, point.x < textContainerOrigin.x {
            let line = editor.line(at: characterIndexForInsertion(at: NSPoint(x: textContainerOrigin.x + 1, y: point.y)))
            editor.foldHoverLine = editor.canFold(line) ? line : nil
        } else {
            editor.foldHoverLine = nil
        }
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        hover(event)
    }

    private func hover(_ event: NSEvent) {
        guard event.modifierFlags.contains(.command), let window else {
            editor?.hover(at: nil)
            if let window, event.type == .mouseMoved {
                let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
                editor?.previewHover(at: bounds.contains(point) && point.x >= textContainerOrigin.x ? characterIndexForInsertion(at: point) : nil)
            }
            return
        }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.contains(point) else { return editor?.hover(at: nil) ?? () }
        editor?.hover(at: characterIndexForInsertion(at: point))
    }

    // Files dragged in become relative links instead of opening.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + [.fileURL]
    }

    private func fileURLs(_ info: NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let op = super.draggingEntered(sender)
        return fileURLs(sender).isEmpty ? op : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let op = super.draggingUpdated(sender)
        return fileURLs(sender).isEmpty ? op : .copy
    }

    /// Text dropped on the editor (or read from a service) goes in through insertText, so its line breaks are made
    /// "\n" like a paste's.
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string, let s = pboard.string(forType: .string) else { return super.readSelection(from: pboard, type: type) }
        insertText(s, replacementRange: selectedRange())
        return true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = fileURLs(sender)
        guard !urls.isEmpty, let editor else { return super.performDragOperation(sender) }
        let index = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
        window?.makeFirstResponder(self)
        editor.insertLinks(to: urls, at: index)
        return true
    }
}

/// Line numbers, change marks and the current-line mark, in the margin left of the text (Edit board): a change
/// bar at the far left, the number, then a thin accent bar on the caret's line. No row is ever tinted.
final class EditorGutter: NSView {
    weak var editor: SourceEditor?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let editor else { return }
        let tv: NSTextView = editor.textView
        guard let tlm = tv.textLayoutManager, let cs = tv.textContentStorage else { return }
        let origin = tv.textContainerOrigin
        let caret = editor.caretLine
        let accent = (Prefs.documentAccent ?? AccentOption.current).nsColor
        let numberAttrs: [NSAttributedString.Key: Any] = [.font: editor.numberFont, .foregroundColor: Palette.editorFaint]
        let currentAttrs: [NSAttributedString.Key: Any] = [.font: editor.numberFont, .foregroundColor: NSColor.labelColor]
        let lineHeight = editor.lineHeight
        let length = (tv.string as NSString).length

        // Rect in the gutter's coordinates equals the text view's, shifted by the gutter's x.
        let top = dirtyRect.minY - origin.y
        let start = tlm.textLayoutFragment(for: CGPoint(x: 1, y: max(0, top)))?.rangeInElement.location ?? cs.documentRange.location

        func drawRow(_ n: Int, y: Double, height: Double) {
            let rowY = y + origin.y
            if let mark = editor.changeMarks[n] {
                let color: NSColor = switch mark {
                case .added: Palette.changeAdded
                case .modified: Palette.changeModified
                case .removedBelow: Palette.changeRemoved
                }
                color.setFill()
                let r = mark == .removedBelow
                    ? NSRect(x: 0, y: rowY + height - 2, width: 6, height: 3)
                    : NSRect(x: 0, y: rowY + 3, width: 3, height: height - 6)
                NSBezierPath(roundedRect: r, xRadius: 1.5, yRadius: 1.5).fill()
            }
            if editor.agentLines.contains(n) {
                Palette.agentChange.setFill()
                NSBezierPath(roundedRect: NSRect(x: 0, y: rowY + 3, width: 3, height: height - 6), xRadius: 1.5, yRadius: 1.5).fill()
            }
            if editor.isFolded(n) || n == editor.foldHoverLine {
                let folded = editor.isFolded(n)
                let path = NSBezierPath()
                let cx = 55.0, cy = rowY + height / 2
                if folded {
                    path.move(to: NSPoint(x: cx - 2, y: cy - 4)); path.line(to: NSPoint(x: cx + 3, y: cy)); path.line(to: NSPoint(x: cx - 2, y: cy + 4))
                } else {
                    path.move(to: NSPoint(x: cx - 4, y: cy - 2)); path.line(to: NSPoint(x: cx, y: cy + 3)); path.line(to: NSPoint(x: cx + 4, y: cy - 2))
                }
                path.close()
                (folded ? accent : Palette.editorDim).setFill()
                path.fill()
            }
            if n == caret {
                accent.setFill()
                NSBezierPath(roundedRect: NSRect(x: 60, y: rowY + 3, width: 2, height: height - 6), xRadius: 1, yRadius: 1).fill()
            }
            guard editor.showsLineNumbers else { return }
            let label = String(n + 1) as NSString
            let attrs = n == caret ? currentAttrs : numberAttrs
            let size = label.size(withAttributes: attrs)
            label.draw(at: NSPoint(x: 48 - size.width, y: rowY + (lineHeight - size.height) / 2), withAttributes: attrs)
        }

        var lastLine = -1
        var lastBottom = 0.0
        tlm.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            let frame = fragment.layoutFragmentFrame
            if frame.minY + origin.y > dirtyRect.maxY { return false }
            let offset = cs.offset(from: cs.documentRange.location, to: fragment.rangeInElement.location)
            let n = editor.line(at: offset)
            drawRow(n, y: frame.minY, height: frame.height)
            lastLine = n
            lastBottom = frame.maxY
            return true
        }
        // The empty last line after a final line break has no fragment of its own.
        if lastLine >= 0, lastLine == editor.lineCount - 2, length > 0, (tv.string as NSString).character(at: length - 1) == 0x0A {
            drawRow(lastLine + 1, y: lastBottom, height: lineHeight)
        } else if length == 0 {
            drawRow(0, y: 0, height: lineHeight)
        }
    }
}
