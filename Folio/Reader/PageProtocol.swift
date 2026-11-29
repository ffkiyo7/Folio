import CoreGraphics
import Foundation

/// Messages the page posts to the "folio" handler. tools/web/src/bridge.js lists them on the page's side.
enum PageMessage: Equatable {
    case ready
    case outline([OutlineItem])
    /// The current heading changed; nil above the first one in a document without headings.
    case heading(String?)
    /// The reading position, after scrolling settles.
    case anchor(ReaderModel.Anchor)
    case link(href: String, newWindow: Bool)
    /// A code block's copy button.
    case copy(String)
    /// What a context menu is about to be opened on.
    case context(WebBridge.ContextInfo)
    /// A comparison pane scrolled to this offset.
    case scroll(Double)
    /// Where the page is scrolled to, for the window's scroll bar.
    case metrics(ScrollMetrics)
    /// A new annotation from the selection.
    case annotate(AnnotationDraft)
    /// Where the annotations were placed: found ones in document order, and those whose text is gone.
    case annotations(found: [String], missing: [String])
    case annotationClicked(String)
    /// The picked annotation's passage has been on screen and scrolled out of view.
    case annotationLeft(String)
    /// The annotation bar's 拷贝.
    case copySelection
    /// Metadata for a new comment triggered from the web page (text selection, image, or codeblock).
    struct CommentDraft: Equatable {
        var startLine: Int
        var endLine: Int
        var kind: KaniFormat.QuoteKind = .text
        var quote: String
        var alt: String?
        var filename: String?
        var disambiguate = false
        var language: String?
        var rect: CGRect
    }

    /// 评论 on the selection/image/codeblock: source lines, kind, text/metadata and viewport rect.
    case comment(CommentDraft)
    /// A comment's avatar cluster or highlight mark was clicked, with its viewport rect for NSPopover anchoring.
    case commentClicked(id: String, rect: CGRect)
    /// The page scrolled beyond threshold while a comment popover/composer may be open.
    case dismissCommentPopover
    /// The threads whose quote isn't in the text any more (it was edited).
    case commentsPlaced(missing: [String])
    case error(message: String, location: String)

    /// `body` as WebKit hands it over: a dictionary of JSON-like values. Nil for anything else.
    init?(body: Any) {
        guard JSONSerialization.isValidJSONObject(body),
              let data = try? JSONSerialization.data(withJSONObject: body),
              let message = try? JSONDecoder().decode(PageMessage.self, from: data) else { return nil }
        self = message
    }
}

extension PageMessage: Decodable {
    private enum Key: String, CodingKey {
        case type, items, id, line, startLine, endLine, kind, delta, href, rawHref, newWindow, text, message, `where`, top, height, view
        case quote, prefix, suffix, color, withNote, found, missing, x, y, w, h
        case alt, filename, disambiguate, language, hasCommentTarget
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        switch try c.decode(String.self, forKey: .type) {
        case "ready":
            self = .ready
        case "outline":
            self = .outline(try c.decodeIfPresent([OutlineItem].self, forKey: .items) ?? [])
        case "heading":
            self = .heading(try c.decodeIfPresent(String.self, forKey: .id))
        case "anchor":
            self = .anchor(ReaderModel.Anchor(line: try c.decode(Int.self, forKey: .line),
                                              delta: try c.decodeIfPresent(Double.self, forKey: .delta) ?? 0))
        case "link":
            self = .link(href: try c.decode(String.self, forKey: .href),
                         newWindow: try c.decodeIfPresent(Bool.self, forKey: .newWindow) ?? false)
        case "copy":
            self = .copy(try c.decode(String.self, forKey: .text))
        case "context":
            self = .context(WebBridge.ContextInfo(href: try c.decodeIfPresent(String.self, forKey: .href),
                                                  rawHref: try c.decodeIfPresent(String.self, forKey: .rawHref),
                                                  text: try c.decodeIfPresent(String.self, forKey: .text) ?? "",
                                                  hasCommentTarget: try c.decodeIfPresent(Bool.self, forKey: .hasCommentTarget) ?? false))
        case "scroll":
            self = .scroll(try c.decode(Double.self, forKey: .top))
        case "metrics":
            self = .metrics(ScrollMetrics(top: try c.decode(Double.self, forKey: .top),
                                          height: try c.decode(Double.self, forKey: .height),
                                          view: try c.decode(Double.self, forKey: .view)))
        case "annotate":
            self = .annotate(AnnotationDraft(
                quote: try c.decode(String.self, forKey: .quote),
                prefix: try c.decodeIfPresent(String.self, forKey: .prefix) ?? "",
                suffix: try c.decodeIfPresent(String.self, forKey: .suffix) ?? "",
                line: try c.decodeIfPresent(Int.self, forKey: .line) ?? 0,
                color: Annotation.Color(rawValue: try c.decodeIfPresent(String.self, forKey: .color) ?? "") ?? .yellow,
                withNote: try c.decodeIfPresent(Bool.self, forKey: .withNote) ?? false))
        case "annotations":
            self = .annotations(found: try c.decodeIfPresent([String].self, forKey: .found) ?? [],
                                missing: try c.decodeIfPresent([String].self, forKey: .missing) ?? [])
        case "annotationClicked":
            self = .annotationClicked(try c.decode(String.self, forKey: .id))
        case "annotationLeft":
            self = .annotationLeft(try c.decode(String.self, forKey: .id))
        case "copySelection":
            self = .copySelection
        case "comment":
            func d(_ k: Key) throws -> Double { try c.decodeIfPresent(Double.self, forKey: k) ?? 0 }
            let line = try c.decodeIfPresent(Int.self, forKey: .line) ?? 0
            let startLine = try c.decodeIfPresent(Int.self, forKey: .startLine) ?? line
            let endLine = try c.decodeIfPresent(Int.self, forKey: .endLine) ?? line
            let kind = (try c.decodeIfPresent(String.self, forKey: .kind)).flatMap(KaniFormat.QuoteKind.init(rawValue:)) ?? .text
            self = .comment(CommentDraft(
                startLine: startLine,
                endLine: endLine,
                kind: kind,
                quote: try c.decodeIfPresent(String.self, forKey: .quote) ?? "",
                alt: try c.decodeIfPresent(String.self, forKey: .alt),
                filename: try c.decodeIfPresent(String.self, forKey: .filename),
                disambiguate: try c.decodeIfPresent(Bool.self, forKey: .disambiguate) ?? false,
                language: try c.decodeIfPresent(String.self, forKey: .language),
                rect: CGRect(x: try d(.x), y: try d(.y), width: try d(.w), height: try d(.h))
            ))
        case "commentClicked":
            func d(_ k: Key) throws -> Double { try c.decodeIfPresent(Double.self, forKey: k) ?? 0 }
            let rect = CGRect(x: try d(.x), y: try d(.y), width: try d(.w), height: try d(.h))
            self = .commentClicked(id: try c.decode(String.self, forKey: .id), rect: rect)
        case "dismissCommentPopover":
            self = .dismissCommentPopover
        case "commentsPlaced":
            self = .commentsPlaced(missing: try c.decodeIfPresent([String].self, forKey: .missing) ?? [])
        case "error":
            self = .error(message: try c.decodeIfPresent(String.self, forKey: .message) ?? "",
                          location: try c.decodeIfPresent(String.self, forKey: .where) ?? "")
        case let type:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "unknown message type \(type)")
        }
    }
}

/// Calls into the page's `window.Folio`; tools/web/src/main.js lists them on the page's side. Queries that
/// return a value (search, selection and document text) are WebBridge's async functions.
enum PageCall {
    /// Replace the document.
    case render(RenderPayload)
    /// Show a diff in the document's place (timeline, compare).
    case renderDiff(DiffPayload)
    /// Follow the other pane of a comparison.
    case scrollTop(Double)
    /// The window's scroll bar was dragged (a comparison's other side follows).
    case scrollToOffset(Double)
    /// The annotations to place now and after every render; `numbers` while the notes panel shows.
    case setAnnotations([Annotation], numbers: Bool)
    case scrollToAnnotation(String)
    /// The annotation picked in the notes card, to report once its passage scrolls out of view; nil for none.
    case watchAnnotation(String?)
    /// 选中文字后自动拷贝.
    case setAutoCopy(Bool)
    /// The selection as a new annotation (the context menu's 高亮 and 添加笔记…).
    case annotateSelection(Annotation.Color, withNote: Bool)
    /// New text at the end of a log.
    case append(String)
    /// An element id, or ":h<n>" for the n-th heading.
    case scrollToHeading(id: String, smooth: Bool)
    /// The file is gone: dim the last content.
    case setStale(Bool)
    case setAccent(String)
    case setStyle(PageStyle)
    /// The reading keys from Settings › 快捷键: renderer name -> characters (ShortcutStore.readingKeys).
    case setKeys([String: String])
    /// Scroll to the n-th match of the last search and mark it.
    case pick(Int)
    case clearSearch
    /// Mark the first hit of `query` on a source line (folder search).
    case reveal(line: Int, query: String)
    /// The comments to render in review mode: items, cached user avatar data URL, and currently active popover id.
    case setComments([[String: Any]], userAvatar: String?, active: String?)
    /// Global review mode toggle: off clears all marks and avatar clusters.
    case setReviewMode(Bool)
    /// Highlights the active thread's mark & avatar cluster while its native popover is open.
    case setActiveComment(String?)
    /// The selection as a new comment: the page answers with a "comment" message.
    case commentSelection
    case scrollToComment(String)

    var script: String {
        switch self {
        case .render: "Folio.render(p)"
        case .renderDiff: "Folio.renderDiff(p)"
        case .scrollTop: "Folio.scrollTop(p)"
        case .scrollToOffset: "Folio.scrollToOffset(p)"
        case .setAnnotations: "Folio.setAnnotations(p)"
        case .scrollToAnnotation: "Folio.scrollToAnnotation(p)"
        case .watchAnnotation: "Folio.watchAnnotation(p)"
        case .setAutoCopy: "Folio.setAutoCopy(p)"
        case .annotateSelection: "Folio.annotateSelection(p.color, p.withNote)"
        case .append: "Folio.append(p)"
        case .scrollToHeading: "Folio.scrollToHeading(p.id, p.smooth)"
        case .setStale: "Folio.setStale(p)"
        case .setAccent: "Folio.setAccent(p)"
        case .setStyle: "Folio.setStyle(p)"
        case .setKeys: "Folio.setKeys(p)"
        case .pick: "Folio.pick(p)"
        case .clearSearch: "Folio.clearSearch()"
        case .reveal: "Folio.reveal(p)"
        case .setComments: "Folio.setComments(p)"
        case .setReviewMode: "Folio.setReviewMode(p)"
        case .setActiveComment: "Folio.setActiveComment(p)"
        case .commentSelection: "Folio.commentSelection()"
        case .scrollToComment: "Folio.scrollToComment(p)"
        }
    }

    var arguments: [String: Any] {
        switch self {
        case .render(let payload): ["p": payload.arguments]
        case .renderDiff(let payload): ["p": payload.arguments]
        case .scrollTop(let top), .scrollToOffset(let top): ["p": top]
        case .setAnnotations(let list, let numbers): ["p": ["items": list.map(\.arguments), "numbers": numbers]]
        case .scrollToAnnotation(let id): ["p": id]
        case .watchAnnotation(let id): ["p": id ?? NSNull()]
        case .setAutoCopy(let on): ["p": on]
        case .annotateSelection(let color, let withNote): ["p": ["color": color.rawValue, "withNote": withNote]]
        case .append(let text): ["p": text]
        case .scrollToHeading(let id, let smooth): ["p": ["id": id, "smooth": smooth]]
        case .setStale(let stale): ["p": stale]
        case .setAccent(let hex): ["p": hex]
        case .setStyle(let style): ["p": style.arguments]
        case .setKeys(let keys): ["p": keys]
        case .pick(let index): ["p": index]
        case .clearSearch: [:]
        case .reveal(let line, let query): ["p": ["line": line, "query": query]]
        case .setComments(let items, let userAvatar, let active):
            [
                "p": [
                    "items": items,
                    "userAvatar": userAvatar as Any? ?? NSNull(),
                    "active": active as Any? ?? NSNull()
                ] as [String: Any]
            ]
        case .setReviewMode(let on): ["p": on]
        case .setActiveComment(let id): ["p": id as Any? ?? NSNull()]
        case .commentSelection: [:]
        case .scrollToComment(let id): ["p": id]
        }
    }

    /// Calls that change the document; a render makes any still queued pointless.
    var changesDocument: Bool {
        switch self {
        case .render, .append, .renderDiff: true
        default: false
        }
    }
}

/// What `Folio.render` takes (tools/web/src/render.js).
struct RenderPayload {
    enum Kind: String { case markdown, code, log, text }

    var text: String
    var kind: Kind
    /// A highlight.js language, for code.
    var language: String?
    /// A re-render of the same file: keep the reading position.
    var preserve = false
    var accent: String
    var stale = false
    var style: PageStyle
    /// The file's folder, which relative links and images resolve against.
    var base: URL?
    /// A heading to scroll to (an element id or ":h<n>").
    var fragment: String?
    /// The reading position saved with the last session.
    var restore: ReaderModel.Anchor?
    /// A folder search hit to mark.
    var reveal: (line: Int, query: String)?
    /// After a change on disk ("刷新后"): the first changed source line to move to, or the end.
    var jump: Int?
    var toEnd = false
    /// "更新于 …" above a Markdown document (DocumentDate).
    var dateLine: String?

    var arguments: [String: Any] {
        var p: [String: Any] = [
            "text": text,
            "kind": kind.rawValue,
            "preserve": preserve,
            "accent": accent,
            "stale": stale,
            "style": style.arguments
        ]
        if let language { p["lang"] = language }
        if let base { p["base"] = base.absoluteString }
        if let fragment { p["fragment"] = fragment }
        if let restore { p["restore"] = ["line": restore.line, "delta": restore.delta] }
        if let reveal { p["reveal"] = ["line": reveal.line, "query": reveal.query] }
        if let jump { p["jump"] = jump }
        if toEnd { p["toEnd"] = true }
        if let dateLine { p["dateLine"] = dateLine }
        return p
    }
}

/// What `Folio.renderDiff` takes (tools/web/src/diff.js).
nonisolated struct DiffPayload: Sendable {
    enum Layout: String, Sendable { case unified, split, left, right }

    var layout: Layout
    var old: [String]
    var new: [String]
    var rows: [LineDiff.Row]
    /// Comparison sides: tint the changes and leave gaps; off shows the file as it is.
    var marked = true
    /// Comparison sides: report scrolling, so the other side follows.
    var sync = false
    /// Scroll to the first change.
    var toChange = false
    /// A scroll offset to keep (re-renders of the same comparison).
    var restore: Double?

    var arguments: [String: Any] {
        var flat: [Int] = []
        flat.reserveCapacity(rows.count * 3)
        for row in rows {
            let kind = switch row.kind {
            case .same: 0
            case .add: 1
            case .del: 2
            case .change: 3
            }
            flat += [kind, row.old ?? -1, row.new ?? -1]
        }
        var p: [String: Any] = ["layout": layout.rawValue, "old": old, "new": new, "rows": flat,
                                "marked": marked, "sync": sync, "toChange": toChange]
        if let restore { p["restore"] = restore }
        return p
    }
}

/// Body text settings for the page (Settings › 外观 › 正文, and the window opacity).
struct PageStyle: Equatable {
    var font: Prefs.BodyFont
    var size: Double
    /// The column's maximum width in points.
    var width: Int
    /// 0…1; below 1 the desktop shows through the page.
    var opacity: Double

    var arguments: [String: Any] {
        ["font": font.rawValue, "size": size, "width": width, "opacity": opacity]
    }
}
