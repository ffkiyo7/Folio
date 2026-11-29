import Foundation

/// One discussion written into a Markdown file as a kani comment block (docs/editing-spec.md §4.3):
///
///     <!-- kani #a3f9 open
///     > 增长了 38%
///     @ruru 2026-11-26 14:02: 这个数字是哪个口径？
///     @claude: 口径一致，都是 7 日活跃。
///     -->
///
/// Any agent that reads the file sees it; it moves with the text it is about.
nonisolated struct KaniThread: Equatable, Sendable, Identifiable {
    enum Status: String, Sendable { case open, done }

    struct Message: Equatable, Sendable {
        var author: String
        /// "YYYY-MM-DD HH:MM", when written.
        var date: String?
        var text: String
    }

    /// Four base36 characters; "~<line>" for a block written without one (`<!-- kani: … -->`).
    var id: String
    var status: Status
    var quote: String?
    var messages: [Message]
    /// The block's source lines.
    var lines: Range<Int> = 0..<0
    /// Leading white space of the block (inside a list item).
    var indent = ""
    /// Written as `<!-- kani: … -->`: rewritten in full the first time Folio changes it.
    var short = false

    var lastAuthor: String? { messages.last?.author }
}

/// Reading and writing kani comment blocks. One implementation for the app and the CLI.
nonisolated enum KaniFormat {
    struct Parsed: Equatable, Sendable {
        var threads: [KaniThread]
        /// First lines of blocks that never close: shown as they are, never dropped.
        var broken: [Int]
    }

    static let unknownAuthor = "未知"
    static let quoteLimit = 80
    static let anchorHalfLimit = 36
    static let anchorSeparator = " … "
    static let codeQuoteLimit = 48

    enum QuoteKind: String, Equatable, Sendable {
        case text, image, code
    }

    // MARK: Reading

    /// "\r\n" is one Character in Swift, so it is split on as well: text that wasn't normalized still has its lines.
    static func lines(_ text: String) -> [String] {
        text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }).map(String.init)
    }

    private static let headingPattern = try! NSRegularExpression(pattern: #"^ {0,3}#{1,6}(?:[ \t]|$)"#)

    /// An ATX heading ("## 标题"), not any line that starts with "#" ("#话题# …").
    static func isHeading(_ line: String) -> Bool {
        headingPattern.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil
    }

    private static let start = try! NSRegularExpression(pattern: #"^([ \t]*)<!--\s*kani(?=[\s:#]|-->|$)"#)

    /// Whether `line` opens a comment block.
    static func isStart(_ line: String) -> Bool {
        start.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil
    }
    private static let header = try! NSRegularExpression(pattern: #"^#([0-9A-Za-z]+)(?:[ \t]+(open|done))?\b"#)
    private static let message = try! NSRegularExpression(pattern: #"^@([^\s:]+)(?:[ \t]+(\d{4}-\d{2}-\d{2} \d{2}:\d{2}))?:[ \t]?(.*)$"#)

    static func parse(_ text: String) -> Parsed {
        let lines = lines(text)
        var threads: [KaniThread] = []
        var broken: [Int] = []
        var fence: String?
        var i = 0
        // Front matter isn't Markdown.
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            var j = 1
            while j < lines.count && !["---", "..."].contains(lines[j].trimmingCharacters(in: .whitespaces)) { j += 1 }
            if j < lines.count { i = j + 1 }
        }
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if trimmed.hasPrefix(open) && trimmed.allSatisfy({ $0 == open.first }) { fence = nil }
                i += 1
                continue
            }
            if let f = MarkdownEditing.fence(in: trimmed) {
                fence = f.marker
                i += 1
                continue
            }
            let ns = line as NSString
            guard let m = start.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else {
                i += 1
                continue
            }
            var end = i
            while end < lines.count && !lines[end].contains("-->") { end += 1 }
            guard end < lines.count else {
                broken.append(i)
                i += 1
                continue
            }
            let indent = ns.substring(with: m.range(at: 1))
            var body = Array(lines[i...end])
            body[0] = String(ns.substring(from: m.range.location + m.range.length))
            if let close = body[body.count - 1].range(of: "-->") { body[body.count - 1] = String(body[body.count - 1][..<close.lowerBound]) }
            var thread = read(body, indent: indent, line: i)
            thread.lines = i..<(end + 1)
            threads.append(thread)
            i = end + 1
        }
        return Parsed(threads: threads, broken: broken)
    }

    /// The block's text between "<!-- kani" and "-->", as lines.
    private static func read(_ body: [String], indent: String, line: Int) -> KaniThread {
        var first = body[0].trimmingCharacters(in: .whitespaces)
        var thread = KaniThread(id: "~\(line)", status: .open, quote: nil, messages: [], indent: indent)
        var rest = Array(body.dropFirst()).map { stripIndent($0, indent) }
        if first.hasPrefix(":") {
            // <!-- kani: 内容 -->
            thread.short = true
            let text = ([String(first.dropFirst()).trimmingCharacters(in: .whitespaces)] + rest)
                .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            thread.messages = [KaniThread.Message(author: unknownAuthor, date: nil, text: unescape(text))]
            return thread
        }
        let ns = first as NSString
        if let m = header.firstMatch(in: first, range: NSRange(location: 0, length: ns.length)) {
            thread.id = ns.substring(with: m.range(at: 1)).lowercased()
            if m.range(at: 2).location != NSNotFound { thread.status = KaniThread.Status(rawValue: ns.substring(with: m.range(at: 2))) ?? .open }
            first = ns.substring(from: m.range.location + m.range.length).trimmingCharacters(in: .whitespaces)
        }
        // Anything after the header on its line is read as the next line.
        if !first.isEmpty { rest.insert(first, at: 0) }
        var continuation: [String] = []
        func flush() {
            guard !continuation.isEmpty else { return }
            if thread.messages.isEmpty {
                thread.messages.append(KaniThread.Message(author: unknownAuthor, date: nil, text: ""))
            }
            var last = thread.messages[thread.messages.count - 1]
            last.text += (last.text.isEmpty ? "" : "\n") + continuation.joined(separator: "\n")
            thread.messages[thread.messages.count - 1] = last
            continuation = []
        }
        for raw in rest {
            if raw.hasPrefix(">") && thread.messages.isEmpty && thread.quote == nil {
                thread.quote = unescape(String(raw.dropFirst()).trimmingCharacters(in: .whitespaces))
                continue
            }
            let ns = raw as NSString
            if let m = message.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) {
                flush()
                let date = m.range(at: 2).location == NSNotFound ? nil : ns.substring(with: m.range(at: 2))
                thread.messages.append(KaniThread.Message(author: ns.substring(with: m.range(at: 1)), date: date,
                                                          text: unescape(ns.substring(with: m.range(at: 3)))))
                continue
            }
            continuation.append(unescapeLine(raw))
        }
        flush()
        // Blank lines at the end of a message are the block's layout, not its content.
        thread.messages = thread.messages.map { var m = $0; m.text = m.text.trimmingCharacters(in: .newlines); return m }
        return thread
    }

    private static func stripIndent(_ line: String, _ indent: String) -> String {
        line.hasPrefix(indent) ? String(line.dropFirst(indent.count)) : line.trimmingCharacters(in: .whitespaces)
    }

    // MARK: Writing

    /// "-->" can't appear inside the comment.
    static func escape(_ text: String) -> String { text.replacingOccurrences(of: "-->", with: "--\\>") }
    static func unescape(_ text: String) -> String { text.replacingOccurrences(of: "--\\>", with: "-->") }

    /// A continuation line starting with "@", ">" or "\" would read as something else: it gets a "\" first.
    private static func escapeLine(_ line: String) -> String {
        let e = escape(line)
        return e.hasPrefix("@") || e.hasPrefix(">") || e.hasPrefix("\\") ? "\\" + e : e
    }

    private static func unescapeLine(_ line: String) -> String {
        let u = unescape(line)
        if u.hasPrefix("\\"), let next = u.dropFirst().first, "@>\\".contains(next) { return String(u.dropFirst()) }
        return u
    }

    /// The block's lines, indented.
    static func block(_ t: KaniThread) -> [String] {
        var out = ["<!-- kani #\(t.id) \(t.status.rawValue)"]
        if let quote = t.quote, !quote.isEmpty { out.append("> " + escape(quote)) }
        for m in t.messages {
            let parts = m.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let head = "@\(m.author)" + (m.date.map { " " + $0 } ?? "") + ": " + escape(parts.first ?? "")
            out.append(head)
            out.append(contentsOf: parts.dropFirst().map(escapeLine))
        }
        out.append("-->")
        return out.map { $0.isEmpty ? $0 : t.indent + $0 }
    }

    /// The quote line for a text selection: one line. Selections ≤ 80 chars stay verbatim; longer ones use
    /// a single-line head-tail anchor `<head ≤ 36> … <tail ≤ 36>` (docs/review-mode-spec.md §1.4).
    static func quote(_ selection: String) -> String {
        let flat = collapseWhitespace(selection)
        guard flat.count > quoteLimit else { return flat }
        let head = String(flat.prefix(anchorHalfLimit)).trimmingCharacters(in: .whitespaces)
        let tail = String(flat.suffix(anchorHalfLimit)).trimmingCharacters(in: .whitespaces)
        return head + anchorSeparator + tail
    }

    /// Structured quote for an image block: `[图片: <alt or filename>]`.
    static func imageQuote(alt: String?, filename: String?, disambiguate: Bool = false) -> String {
        let a = collapseWhitespace(alt ?? "")
        let f = collapseWhitespace(filename ?? "")
        let raw: String
        if disambiguate {
            if !a.isEmpty && !f.isEmpty && a != f { raw = "\(a) (\(f))" }
            else { raw = !f.isEmpty ? f : (!a.isEmpty ? a : "image") }
        } else {
            raw = !a.isEmpty ? a : (!f.isEmpty ? f : "image")
        }
        let maxLabel = quoteLimit - 6 // "[图片: " (5) + "]" (1)
        let label = raw.count > maxLabel ? String(raw.prefix(maxLabel - 1)) + "…" : raw
        return "[图片: \(label)]"
    }

    /// Structured quote for a code block: `[代码: <lang> <first non-empty line ≤ 48 chars>]`.
    static func codeQuote(language: String?, code: String) -> String {
        let lang = collapseWhitespace(language ?? "")
        let firstLine = code.split(whereSeparator: \.isNewline)
            .map { collapseWhitespace(String($0)) }
            .first { !$0.isEmpty } ?? ""
        let snippet: String
        if firstLine.count > codeQuoteLimit {
            snippet = String(firstLine.prefix(codeQuoteLimit - 1)) + "…"
        } else {
            snippet = firstLine
        }
        let body: String
        if !lang.isEmpty && !snippet.isEmpty {
            let maxTotal = quoteLimit - 6 // "[代码: " + "]"
            let trimmedLang = lang.count > 20 ? String(lang.prefix(20)) : lang
            let remaining = max(1, maxTotal - trimmedLang.count - 1)
            let fitted = snippet.count > remaining ? String(snippet.prefix(max(1, remaining - 1))) + "…" : snippet
            body = "\(trimmedLang) \(fitted)"
        } else if !lang.isEmpty {
            body = lang
        } else {
            body = snippet
        }
        return body.isEmpty ? "[代码]" : "[代码: \(body)]"
    }

    private static func collapseWhitespace(_ s: String) -> String {
        s.split(whereSeparator: \.isNewline).joined(separator: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    static func newID(taken: Set<String>) -> String {
        let digits = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        while true {
            let id = String((0..<4).map { _ in digits.randomElement()! })
            if !taken.contains(id) { return id }
        }
    }

    static func timestamp(_ date: Date = .now) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: date)
    }

    // MARK: Where a new block goes

    struct Place: Equatable {
        /// The block's lines go before this line.
        var line: Int
        var indent: String
        /// Blank lines around it (never inside a list item: they'd make the list loose).
        var blankBefore: Bool
        var blankAfter: Bool
    }

    private static func isBlank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespaces).isEmpty }
    private static func width(_ s: String) -> Int {
        var n = 0
        for c in s { if c == " " { n += 1 } else if c == "\t" { n += 4 } else { break } }
        return n
    }

    /// After the block the text at `line` belongs to (docs/editing-spec.md §4.3): a list item's own content and
    /// children, else the whole top-level block; never inside a code block, table or front matter. Comments
    /// already on that block stay first.
    static func place(_ text: String, after line: Int) -> Place {
        let lines = lines(text)
        let n = lines.count
        guard n > 0 else { return Place(line: 0, indent: "", blankBefore: false, blankAfter: false) }
        let target = min(max(line, 0), n - 1)
        // Fences and front matter, from the top.
        var fenceOf = [Int?](repeating: nil, count: n) // the opening line of the fence a line is in
        var fenceEnd: [Int: Int] = [:]
        var frontEnd = -1
        if lines[0].trimmingCharacters(in: .whitespaces) == "---" {
            var j = 1
            while j < n && !["---", "..."].contains(lines[j].trimmingCharacters(in: .whitespaces)) { j += 1 }
            if j < n { frontEnd = j }
        }
        var open: (line: Int, marker: String)?
        for i in max(0, frontEnd + 1)..<n {
            let t = lines[i].trimmingCharacters(in: .whitespaces)
            if let o = open {
                fenceOf[i] = o.line
                if t.hasPrefix(o.marker) && t.allSatisfy({ $0 == o.marker.first }) { fenceEnd[o.line] = i; open = nil }
            } else if let f = MarkdownEditing.fence(in: t) {
                open = (i, f.marker)
                fenceOf[i] = i
            }
        }
        if let o = open { fenceEnd[o.line] = n - 1 }

        func afterComments(_ at: Int, indent: String, blank: Bool) -> Int {
            // Existing comment blocks right after this one: the new one goes below them.
            var at = at
            while true {
                var k = at
                if blank { while k < n && isBlank(lines[k]) { k += 1 } }
                guard k < n, lines[k].hasPrefix(indent), start.firstMatch(in: lines[k], range: NSRange(location: 0, length: (lines[k] as NSString).length)) != nil,
                      width(lines[k]) == width(indent) else { return at }
                var e = k
                while e < n && !lines[e].contains("-->") { e += 1 }
                guard e < n else { return at }
                at = e + 1
            }
        }

        if target <= frontEnd {
            let at = afterComments(frontEnd + 1, indent: "", blank: true)
            return Place(line: at, indent: "", blankBefore: true, blankAfter: at < n && !isBlank(lines[at]))
        }
        func listPlace(_ line: Int) -> Place? {
            Self.listPlace(line, lines: lines, fenceOf: fenceOf, afterComments: afterComments)
        }
        if let f = fenceOf[target] {
            // A fence inside a list item goes with the item: a block at column 0 would split the list in two.
            if width(lines[f]) > 0, let p = listPlace(f) { return p }
            let end = (fenceEnd[f] ?? n - 1) + 1
            let at = afterComments(end, indent: "", blank: true)
            return Place(line: at, indent: "", blankBefore: true, blankAfter: at < n && !isBlank(lines[at]))
        }
        if let p = listPlace(target) { return p }

        // A top-level block: up to the next blank line (a heading is one line, a fence runs to its end).
        var s = target
        while s > 0 && !isBlank(lines[s - 1]) && fenceOf[s - 1] == nil { s -= 1 }
        var end = s
        if isHeading(lines[target]) {
            end = target + 1
        } else {
            while end < n && !isBlank(lines[end]) {
                if let f = fenceOf[end], f == end { end = (fenceEnd[f] ?? n - 1) + 1; continue }
                end += 1
            }
        }
        let at = afterComments(end, indent: "", blank: true)
        return Place(line: at, indent: "", blankBefore: true, blankAfter: at < n && !isBlank(lines[at]))
    }

    /// After the list item `target` is in, inside it; nil outside a list.
    private static func listPlace(_ target: Int, lines: [String], fenceOf: [Int?],
                                  afterComments: (Int, String, Bool) -> Int) -> Place? {
        let n = lines.count
        // The list item the line is in: its own line, or the nearest marker above with less indentation.
        var item: Int?
        var i = target
        while i >= 0 {
            let l = lines[i]
            if isBlank(l) {
                // The item goes on above a blank line only when the line below it is indented.
                if i < target && width(lines[i + 1]) > 0 { i -= 1; continue }
                break
            }
            let inFence = fenceOf[i] != nil && fenceOf[i] != i
            if !inFence, let m = MarkdownEditing.marker(in: l), !m.isQuote, i == target || width(m.indent) < width(lines[target]) {
                item = i
                break
            }
            if !inFence && width(l) == 0 { break }
            i -= 1
        }
        if let s = item, let m = MarkdownEditing.marker(in: lines[s]) {
            let column = width(m.indent) + m.marker.count
            var last = s
            var j = s + 1
            while j < n {
                let l = lines[j]
                if isBlank(l) {
                    var k = j
                    while k < n && isBlank(lines[k]) { k += 1 }
                    if k < n && width(lines[k]) >= column { j = k; continue }
                    break
                }
                let inFence = fenceOf[j] != nil && fenceOf[j] != j
                if inFence || width(l) >= column { last = j; j += 1; continue }
                if MarkdownEditing.marker(in: l) != nil { break }
                // A lazy continuation of the item's paragraph.
                if !isBlank(lines[j - 1]) && !isHeading(l) && MarkdownEditing.fence(in: l) == nil {
                    last = j
                    j += 1
                    continue
                }
                break
            }
            let indent = String(repeating: " ", count: column)
            let at = afterComments(last + 1, indent, false)
            return Place(line: at, indent: indent, blankBefore: false, blankAfter: false)
        }
        return nil
    }

    // MARK: Changing the text

    /// `text` with a new thread after the block at `line`.
    static func adding(_ thread: KaniThread, to text: String, after line: Int) -> String {
        var lines = lines(text)
        let p = place(text, after: line)
        var t = thread
        t.indent = p.indent
        var insert = block(t)
        // A blank line already there counts.
        if p.blankBefore && p.line > 0 && !isBlank(lines[p.line - 1]) { insert.insert("", at: 0) }
        if p.blankAfter { insert.append("") }
        if p.line >= lines.count, let last = lines.last, last.isEmpty {
            // Before the file's final line break.
            lines.insert(contentsOf: insert, at: lines.count - 1)
        } else {
            lines.insert(contentsOf: insert, at: min(p.line, lines.count))
        }
        return lines.joined(separator: "\n")
    }

    /// `text` with thread `id` rewritten by `change` (nil removes it, with a blank line left by it).
    static func changing(_ id: String, in text: String, _ change: (KaniThread) -> KaniThread?) -> String? {
        let parsed = parse(text)
        guard let thread = parsed.threads.first(where: { $0.id == id }) else { return nil }
        var lines = lines(text)
        if let updated = change(thread) {
            var t = updated
            t.indent = thread.indent
            lines.replaceSubrange(thread.lines, with: block(t))
        } else {
            var range = thread.lines
            // The blank line that was added with it goes too.
            if range.upperBound < lines.count && isBlank(lines[range.upperBound]) && (range.lowerBound == 0 || isBlank(lines[range.lowerBound - 1])) {
                range = range.lowerBound..<(range.upperBound + 1)
            }
            lines.removeSubrange(range)
        }
        return lines.joined(separator: "\n")
    }

    /// Ids in the file, so a new one doesn't repeat them.
    static func ids(_ text: String) -> Set<String> { Set(parse(text).threads.map(\.id)) }

    /// A short block gets an id when Folio first changes it.
    static func full(_ t: KaniThread, taken: Set<String>) -> KaniThread {
        guard t.short || t.id.hasPrefix("~") else { return t }
        var t = t
        t.id = newID(taken: taken)
        t.short = false
        return t
    }

    /// The text without its comment blocks: 拷贝为 Markdown leaves them out (D6).
    static func stripped(_ text: String) -> String {
        let parsed = parse(text)
        guard !parsed.threads.isEmpty else { return text }
        var lines = lines(text)
        for t in parsed.threads.reversed() {
            var range = t.lines
            if range.upperBound < lines.count && isBlank(lines[range.upperBound]) && (range.lowerBound == 0 || isBlank(lines[range.lowerBound - 1])) {
                range = range.lowerBound..<(range.upperBound + 1)
            }
            lines.removeSubrange(range)
        }
        return lines.joined(separator: "\n")
    }

    /// `text` with all threads in `ids` removed in one pass, along with each block's accompanying blank line.
    static func removing(_ ids: Set<String>, in text: String) -> String? {
        guard !ids.isEmpty else { return nil }
        let parsed = parse(text)
        let targets = parsed.threads.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return nil }
        var lines = lines(text)
        for t in targets.reversed() {
            var range = t.lines
            if range.upperBound < lines.count && isBlank(lines[range.upperBound]) && (range.lowerBound == 0 || isBlank(lines[range.lowerBound - 1])) {
                range = range.lowerBound..<(range.upperBound + 1)
            }
            lines.removeSubrange(range)
        }
        return lines.joined(separator: "\n")
    }

    /// Where an archived thread goes back (重新打开): after the block holding its quote (the occurrence nearest the
    /// line it was on), else after the block now at that line, else at the end.
    static func reopenLine(_ text: String, quote: String?, line: Int) -> Int {
        let lines = lines(text)
        if let quote, !quote.isEmpty {
            let probes = reopenProbes(for: quote)
            for probe in probes where !probe.isEmpty {
                let hits = lines.indices.filter { lines[$0].contains(probe) }
                if let best = hits.min(by: { abs($0 - line) < abs($1 - line) }) { return best }
            }
        }
        if line < lines.count { return line }
        return max(0, lines.count - 1)
    }

    /// Candidate search probes ordered by preference: tail of a head-tail anchor first (since comments sit after
    /// the selection's end block), then head; structured image/code quotes probe by their payload.
    private static func reopenProbes(for quote: String) -> [String] {
        if let range = quote.range(of: anchorSeparator) {
            let head = String(quote[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let tail = String(quote[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !head.isEmpty && !tail.isEmpty {
                return [String(tail.suffix(24)), String(tail.prefix(24)), String(head.prefix(24))]
            }
        }
        if quote.hasPrefix("[图片: "), quote.hasSuffix("]") {
            let inner = String(quote.dropFirst(5).dropLast()).trimmingCharacters(in: .whitespaces)
            return [String(inner.prefix(24))]
        }
        if quote.hasPrefix("[代码: "), quote.hasSuffix("]") {
            let inner = String(quote.dropFirst(5).dropLast()).trimmingCharacters(in: .whitespaces)
            let withoutLang = inner.firstIndex(of: " ").map { String(inner[inner.index(after: $0)...]) } ?? inner
            let clean = withoutLang.hasSuffix("…") ? String(withoutLang.dropLast()) : withoutLang
            return [String(clean.prefix(24)), String(inner.prefix(24))]
        }
        let needle = quote.hasSuffix("…") ? String(quote.dropLast()) : quote
        return [String(needle.prefix(24))]
    }
}
