import Foundation

/// What a run of source text is drawn as in the source view (docs/editing-spec.md §1.2): only colors and weight,
/// never a size, a background or a rule.
nonisolated enum SyntaxStyle: Int, Equatable, Sendable {
    case dim, heading, bold, italic, boldItalic, code, keyword, type, string, linkText, path, missingPath, comment
}

nonisolated struct SyntaxSpan: Equatable, Sendable {
    /// UTF-16 range within the line.
    var range: NSRange
    var style: SyntaxStyle
}

/// One source line's styling.
nonisolated struct LineSyntax: Equatable, Sendable {
    var spans: [SyntaxSpan] = []
    /// The whole line is a heading: bold, its "#"s dimmed.
    var heading = false
    /// A list item's or quote's leading part, in UTF-16 units: wrapped lines line up after it.
    var hanging = 0
}

/// Where a line starts: in ordinary Markdown, front matter, a fenced code block or an HTML comment (comment
/// blocks among them).
nonisolated enum BlockState: Equatable, Sendable {
    /// The first line, where front matter may start.
    case start
    case normal
    case frontMatter
    case fence(marker: String, language: String)
    case comment
}

/// Splits Markdown source into styled runs a line at a time; the block state carries fences and comments from
/// one line to the next, so an edit only restyles until the state settles again.
nonisolated enum MarkdownSyntax {
    /// `exists` says whether a relative path written in the file names something on disk.
    static func line(_ line: String, state: BlockState, exists: (String) -> Bool = { _ in true }) -> (LineSyntax, BlockState) {
        let ns = line as NSString
        let all = NSRange(location: 0, length: ns.length)
        var out = LineSyntax()
        switch state {
        case .frontMatter:
            out.spans = [SyntaxSpan(range: all, style: .dim)]
            let t = line.trimmingCharacters(in: .whitespaces)
            return (out, t == "---" || t == "..." ? .normal : .frontMatter)
        case .fence(let marker, let language):
            if let f = MarkdownEditing.fence(in: line), f.marker.first == marker.first, f.marker.count >= marker.count, f.info.isEmpty {
                out.spans = [SyntaxSpan(range: all, style: .dim)]
                return (out, .normal)
            }
            out.spans = code(line, language: language)
            return (out, state)
        case .comment:
            let end = ns.range(of: "-->")
            if end.location == NSNotFound {
                out.spans = [SyntaxSpan(range: all, style: .comment)]
                return (out, .comment)
            }
            let upTo = NSRange(location: 0, length: end.location + end.length)
            out.spans = [SyntaxSpan(range: upTo, style: .comment)]
            return (out, .normal)
        case .start where line.trimmingCharacters(in: .whitespaces) == "---":
            out.spans = [SyntaxSpan(range: all, style: .dim)]
            return (out, .frontMatter)
        case .start, .normal:
            break
        }

        if let f = MarkdownEditing.fence(in: line) {
            out.spans = [SyntaxSpan(range: all, style: .dim)]
            let language = f.info.split(separator: " ").first.map(String.init) ?? ""
            return (out, .fence(marker: f.marker, language: language.lowercased()))
        }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("<!--") {
            let start = ns.range(of: "<!--")
            let close = ns.range(of: "-->", options: [], range: NSRange(location: start.location + 4, length: ns.length - start.location - 4))
            if close.location == NSNotFound {
                out.spans = [SyntaxSpan(range: NSRange(location: start.location, length: ns.length - start.location), style: .comment)]
                return (out, .comment)
            }
        }
        if rule.firstMatch(in: line, range: all) != nil || setext.firstMatch(in: line, range: all) != nil {
            out.spans = [SyntaxSpan(range: all, style: .dim)]
            return (out, .normal)
        }

        var taken: [NSRange] = []
        func add(_ range: NSRange, _ style: SyntaxStyle) {
            guard range.length > 0 else { return }
            out.spans.append(SyntaxSpan(range: range, style: style))
        }
        var bodyStart = 0
        if let m = heading.firstMatch(in: line, range: all) {
            out.heading = true
            let marks = m.range(at: 1)
            add(NSRange(location: 0, length: marks.location + marks.length), .dim)
            bodyStart = marks.location + marks.length
            // A closing run of #s is markup too.
            if let close = headingClose.firstMatch(in: line, range: NSRange(location: bodyStart, length: ns.length - bodyStart)) {
                add(close.range, .dim)
                taken.append(close.range)
            }
        } else if let marker = MarkdownEditing.marker(in: line) {
            out.hanging = marker.sourceLength
            add(NSRange(location: marker.indent.utf16.count, length: marker.sourceLength - marker.indent.utf16.count), .dim)
            bodyStart = marker.sourceLength
        }
        let body = NSRange(location: bodyStart, length: ns.length - bodyStart)
        if line.contains("|") && (trimmed.hasPrefix("|") || tableDelimiter.firstMatch(in: line, range: all) != nil) {
            for m in pipe.matches(in: line, range: body) { add(m.range, .dim); taken.append(m.range) }
            if tableDelimiter.firstMatch(in: line, range: all) != nil { add(body, .dim); return (out, .normal) }
        }

        func free(_ r: NSRange) -> Bool { !taken.contains { NSIntersectionRange($0, r).length > 0 } }

        for m in inlineComment.matches(in: line, range: body) where free(m.range) {
            add(m.range, .comment)
            taken.append(m.range)
        }
        for m in inlineCode.matches(in: line, range: body) where free(m.range) {
            let ticks = m.range(at: 1).length
            add(NSRange(location: m.range.location, length: ticks), .dim)
            let inner = NSRange(location: m.range.location + ticks, length: m.range.length - 2 * ticks)
            add(inner, .code)
            add(NSRange(location: m.range.location + m.range.length - ticks, length: ticks), .dim)
            for p in PathLinks.candidates(in: ns, range: inner) where !PathLinks.isAbsolute(ns.substring(with: p)) && !exists(ns.substring(with: p)) {
                add(p, .missingPath)
            }
            taken.append(m.range)
        }
        for m in link.matches(in: line, range: body) where free(m.range) {
            let text = m.range(at: 1), target = m.range(at: 2)
            add(NSRange(location: m.range.location, length: text.location - m.range.location), .dim)
            add(text, .linkText)
            let rest = NSRange(location: text.location + text.length, length: m.range.location + m.range.length - text.location - text.length)
            add(rest, .dim)
            let url = ns.substring(with: target)
            if PathLinks.isRelativeTarget(url), !exists(PathLinks.withoutFragment(url.removingPercentEncoding ?? url)) {
                add(target, .missingPath)
            }
            taken.append(m.range)
        }
        for m in autolink.matches(in: line, range: body) where free(m.range) {
            add(m.range, .dim)
            taken.append(m.range)
        }
        for (pattern, style, width) in [(boldItalic, SyntaxStyle.boldItalic, 3), (bold, .bold, 2), (italic, .italic, 1), (strike, .dim, 2)] {
            for m in pattern.matches(in: line, range: body) where free(m.range) {
                add(NSRange(location: m.range.location, length: width), .dim)
                if style != .dim {
                    add(NSRange(location: m.range.location + width, length: m.range.length - 2 * width), style)
                }
                add(NSRange(location: m.range.location + m.range.length - width, length: width), .dim)
                taken.append(m.range)
            }
        }
        for p in PathLinks.candidates(in: ns, range: body) where free(p) {
            let path = ns.substring(with: p)
            add(p, PathLinks.isAbsolute(path) || exists(path) ? .path : .missingPath)
        }
        if trimmed.hasPrefix("<!--") == false, let open = ns.range(of: "<!--").nonEmpty, free(open),
           ns.range(of: "-->", options: [], range: NSRange(location: open.location, length: ns.length - open.location)).location == NSNotFound {
            add(NSRange(location: open.location, length: ns.length - open.location), .comment)
            return (out, .comment)
        }
        out.spans.sort { $0.range.location < $1.range.location }
        return (out, .normal)
    }

    // MARK: Code blocks

    /// A light tokenizer for any language: comments, strings, numbers, keywords, and capitalized names as types.
    static func code(_ line: String, language: String) -> [SyntaxSpan] {
        let ns = line as NSString
        let all = NSRange(location: 0, length: ns.length)
        guard !language.isEmpty, language != "text", language != "markdown", language != "md" else {
            return [SyntaxSpan(range: all, style: .code)]
        }
        var spans: [SyntaxSpan] = []
        var taken: [NSRange] = []
        func free(_ r: NSRange) -> Bool { !taken.contains { NSIntersectionRange($0, r).length > 0 } }
        let hashComments = ["sh", "bash", "zsh", "shell", "console", "python", "py", "ruby", "rb", "yaml", "yml", "toml",
                            "ini", "perl", "r", "makefile", "dockerfile", "conf", "nix"].contains(language)
        let comment = hashComments ? hashComment : slashComment
        var tokens: [(NSRegularExpression, SyntaxStyle)] = [(string, .string), (comment, .comment)]
        if language == "sql" { tokens.append((dashComment, .comment)) }
        for (pattern, style) in tokens {
            for m in pattern.matches(in: line, range: all) where free(m.range) {
                spans.append(SyntaxSpan(range: m.range, style: style))
                taken.append(m.range)
            }
        }
        for m in word.matches(in: line, range: all) where free(m.range) {
            let w = ns.substring(with: m.range)
            if keywords.contains(w) {
                spans.append(SyntaxSpan(range: m.range, style: .keyword))
            } else if let first = w.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(first), w.count > 1 {
                spans.append(SyntaxSpan(range: m.range, style: .type))
            } else if let first = w.unicodeScalars.first, CharacterSet.decimalDigits.contains(first) {
                spans.append(SyntaxSpan(range: m.range, style: .string))
            }
        }
        return spans.sorted { $0.range.location < $1.range.location }
    }

    static let keywords: Set<String> = [
        "let", "var", "func", "fn", "def", "function", "const", "class", "struct", "enum", "protocol", "interface",
        "extension", "impl", "trait", "type", "typealias", "import", "export", "from", "package", "use", "module",
        "return", "if", "else", "elif", "guard", "switch", "case", "default", "match", "for", "while", "repeat", "do",
        "in", "of", "break", "continue", "try", "catch", "throw", "throws", "await", "async", "yield", "defer",
        "static", "private", "public", "internal", "fileprivate", "open", "final", "override", "mut", "pub", "self",
        "Self", "this", "super", "nil", "null", "None", "true", "false", "True", "False", "new", "delete", "and", "or",
        "not", "is", "as", "with", "lambda", "pass", "raise", "except", "finally", "echo", "then", "fi", "done", "esac",
        "select", "where", "insert", "update", "into", "values", "create", "table", "go", "chan", "map", "nonisolated",
        "isolated", "some", "any", "inout", "init", "deinit", "get", "set", "willSet", "didSet", "lazy", "weak", "unowned"
    ]

    // MARK: Patterns

    private static func re(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern) }

    private static let heading = re(#"^ {0,3}(#{1,6})(?:[ \t]+|$)"#)
    private static let headingClose = re(#"[ \t]+#+[ \t]*$"#)
    private static let rule = re(#"^ {0,3}(?:(?:\*[ \t]*){3,}|(?:-[ \t]*){3,}|(?:_[ \t]*){3,})$"#)
    private static let setext = re(#"^ {0,3}=+[ \t]*$"#)
    private static let tableDelimiter = re(#"^[ \t]*\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)+\|?[ \t]*$"#)
    private static let pipe = re(#"(?<!\\)\|"#)
    private static let inlineCode = re(#"(`+)(?!`)(.+?)(?<!`)\1(?!`)"#)
    private static let inlineComment = re(#"<!--.*?-->"#)
    private static let link = re(#"!?\[([^\]\n]*)\]\(([^)\s]*)(?:[ \t]+"[^"]*")?\)"#)
    private static let autolink = re(#"<(?:https?|mailto|file):[^>\s]+>"#)
    private static let boldItalic = re(#"(?<![*\\])\*\*\*(?=\S)(.+?)(?<=\S)\*\*\*(?!\*)"#)
    private static let bold = re(#"(?<![*\\])\*\*(?=\S)(.+?)(?<=\S)\*\*(?!\*)|(?<![_\w\\])__(?=\S)(.+?)(?<=\S)__(?![_\w])"#)
    private static let italic = re(#"(?<![*\\\w])\*(?=[^\s*])(.+?)(?<=[^\s*\\])\*(?![*\w])|(?<![_\w\\])_(?=[^\s_])(.+?)(?<=[^\s_\\])_(?![_\w])"#)
    private static let strike = re(#"(?<!~)~~(?=\S)(.+?)(?<=\S)~~(?!~)"#)
    private static let string = re(#""(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'"#)
    private static let slashComment = re(#"//.*$|/\*.*?\*/"#)
    private static let hashComment = re(#"(?:^|(?<=\s))#.*$"#)
    private static let dashComment = re(#"--.*$"#)
    private static let word = re(#"\b[A-Za-z_][A-Za-z0-9_]*\b|\b\d[\d_.]*\b"#)
}

private extension NSRange {
    nonisolated var nonEmpty: NSRange? { location == NSNotFound ? nil : self }
}

/// Paths written in a document, and links to files (docs/editing-spec.md §1.4): what looks like a path in the
/// repository (`docs/spec.md`, `docs/milestones/`), resolved against the file's folder and then the repository's
/// root.
nonisolated enum PathLinks {
    /// A run of path segments with at least one "/", ending in a file name with an extension or in "/". It starts
    /// with an ASCII character, so a path right after Chinese text ("写进docs/a.md") starts at the path.
    private static let pattern = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9_/~.:@\-])((?:~/|\.{1,2}/|/)?[A-Za-z0-9_@+\-.][\w.@+\-]*/(?:[\w@+\-][\w.@+\-]*/)*(?:[\w@+\-][\w.@+\-]*\.[A-Za-z0-9]{1,10})?)(?![\w/])"#)

    static func candidates(in text: NSString, range: NSRange) -> [NSRange] {
        pattern.matches(in: text as String, range: range).compactMap { m in
            let r = m.range(at: 1)
            let s = text.substring(with: r)
            // "./" or "../" alone, and "//" runs, aren't paths.
            guard s.contains(where: { $0.isLetter || $0.isNumber }), !s.contains("//") else { return nil }
            return r
        }
    }

    static func isAbsolute(_ path: String) -> Bool { path.hasPrefix("/") || path.hasPrefix("~") }

    /// A link target that points at a file next to this one: no scheme, not just a fragment.
    static func isRelativeTarget(_ target: String) -> Bool {
        guard !target.isEmpty, !target.hasPrefix("#"), !isAbsolute(target) else { return false }
        return !target.contains(":")
    }

    static func withoutFragment(_ path: String) -> String {
        path.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? path
    }

    /// Where a written path points: absolute and `~/` paths as they are; others from the file's folder, then from
    /// the repository's root. Nil when nothing is there.
    static func resolve(_ written: String, folder: URL, root: URL?) -> URL? {
        let path = withoutFragment(written.removingPercentEncoding ?? written)
        guard !path.isEmpty else { return nil }
        let fm = FileManager.default
        if path.hasPrefix("~/") {
            let url = fm.homeDirectoryForCurrentUser.appendingPathComponent(String(path.dropFirst(2)))
            return fm.fileExists(atPath: url.path) ? url.standardizedFileURL : nil
        }
        if path.hasPrefix("/") { return fm.fileExists(atPath: path) ? URL(fileURLWithPath: path).standardizedFileURL : nil }
        for base in [folder, root].compactMap({ $0 }) {
            let url = base.appendingPathComponent(path).standardizedFileURL
            if fm.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    /// The fragment after "#", if any.
    static func fragment(_ written: String) -> String? {
        guard let hash = written.firstIndex(of: "#") else { return nil }
        let f = String(written[written.index(after: hash)...])
        return f.isEmpty ? nil : (f.removingPercentEncoding ?? f)
    }

    /// `target` relative to `folder`, for a Markdown link: "../", segments, spaces and parentheses escaped.
    static func relative(from folder: URL, to target: URL) -> String {
        let from = folder.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let to = target.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        var common = 0
        while common < from.count && common < to.count && from[common] == to[common] { common += 1 }
        let parts = Array(repeating: "..", count: from.count - common) + to[common...]
        let path = parts.joined(separator: "/")
        return path.replacingOccurrences(of: " ", with: "%20").replacingOccurrences(of: "(", with: "%28")
            .replacingOccurrences(of: ")", with: "%29")
    }

    /// What a ⌘-click at `index` (UTF-16, within `line`) points at: a link's target or a path written in the text.
    static func target(in line: NSString, at index: Int) -> String? {
        let all = NSRange(location: 0, length: line.length)
        let link = try! NSRegularExpression(pattern: #"!?\[([^\]\n]*)\]\(([^)\s]*)(?:[ \t]+"[^"]*")?\)"#)
        for m in link.matches(in: line as String, range: all) where NSLocationInRange(index, m.range) {
            let target = line.substring(with: m.range(at: 2))
            return target.isEmpty ? nil : target
        }
        for r in candidates(in: line, range: all) where NSLocationInRange(index, r) {
            var r = r
            // A fragment written after the path ("docs/a.md#保存") goes with it.
            var end = r.location + r.length
            if end < line.length, line.character(at: end) == 0x23 {
                while end < line.length, let s = Unicode.Scalar(line.character(at: end)),
                      !CharacterSet.whitespacesAndNewlines.contains(s), !"）),.;，。；".unicodeScalars.contains(s) {
                    end += 1
                }
                r.length = end - r.location
            }
            return line.substring(with: r)
        }
        return nil
    }
}

/// Words and characters for the path line's hover (docs/editing-spec.md §1.4), and which words spell checking
/// leaves alone.
nonisolated enum TextStats {
    struct Counts: Equatable, Sendable {
        var words: Int
        var characters: Int
        /// Minutes, rounded up; at least one for any text.
        var minutes: Int
    }

    /// Each CJK character counts as a word, as do runs of letters and digits; characters leave out white space.
    static func count(_ text: String) -> Counts {
        var words = 0, cjk = 0, characters = 0
        var inWord = false
        for scalar in text.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                inWord = false
                continue
            }
            characters += 1
            if isCJK(scalar) {
                cjk += 1
                inWord = false
            } else if CharacterSet.alphanumerics.contains(scalar) {
                if !inWord { words += 1 }
                inWord = true
            } else {
                inWord = false
            }
        }
        let minutes = characters == 0 ? 0 : max(1, Int((Double(cjk) / 400 + Double(words) / 230).rounded(.up)))
        return Counts(words: words + cjk, characters: characters, minutes: minutes)
    }

    static func isCJK(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0x20000...0x2FA1F: true
        default: false
        }
    }

    /// Code names, paths, URLs and CJK text aren't spelled: camelCase, snake_case, dotted names, anything with a
    /// slash or a digit.
    static func skipsSpelling(_ word: String) -> Bool {
        if word.unicodeScalars.contains(where: isCJK) { return true }
        if word.contains(where: { "/_.:@\\#".contains($0) || $0.isNumber }) { return true }
        let scalars = Array(word.unicodeScalars)
        for i in 1..<max(1, scalars.count) where CharacterSet.uppercaseLetters.contains(scalars[i])
            && CharacterSet.lowercaseLetters.contains(scalars[i - 1]) {
            return true
        }
        return false
    }
}

/// The outline of the source while it is being edited (docs/editing-spec.md §1.1): the same headings the page
/// lists, found in the text, so the sidebar follows the buffer. Ids are "src:<line>".
enum SourceOutline {
    static let prefix = "src:"

    struct Heading: Equatable, Sendable {
        var line: Int
        var level: Int
        var text: String
    }

    static func headings(_ text: String) -> [Heading] {
        var state = BlockState.start
        var found: [Heading] = []
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var previous: (line: Int, text: String)?
        for (n, raw) in lines.enumerated() {
            let line = String(raw)
            let before = state
            if case .fence = before {
                state = MarkdownSyntax.line(line, state: before).1
                previous = nil
                continue
            }
            if before == .frontMatter || before == .comment || (before == .start && line.trimmingCharacters(in: .whitespaces) == "---") {
                state = MarkdownSyntax.line(line, state: before).1
                previous = nil
                continue
            }
            state = blockState(after: line, from: before)
            if let m = atx.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) {
                let level = m.range(at: 1).length
                found.append(Heading(line: n, level: level, text: plain((line as NSString).substring(with: m.range(at: 2)))))
                previous = nil
                continue
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let p = previous, !trimmed.isEmpty, trimmed.allSatisfy({ $0 == "=" }) || (trimmed.allSatisfy({ $0 == "-" }) && trimmed.count >= 2) {
                found.append(Heading(line: p.line, level: trimmed.first == "=" ? 1 : 2, text: plain(p.text)))
                previous = nil
                continue
            }
            let isParagraph = !trimmed.isEmpty && MarkdownEditing.marker(in: line) == nil && !trimmed.hasPrefix("|")
                && !trimmed.hasPrefix("<") && MarkdownEditing.fence(in: line) == nil
            previous = isParagraph ? (n, trimmed) : nil
        }
        return found
    }

    /// The outline the sidebar shows: a single H1 is the title and is left out, as on the page.
    static func items(_ text: String) -> [OutlineItem] {
        let all = headings(text)
        let h1 = all.filter { $0.level == 1 }
        let shown = h1.count == 1 ? all.filter { $0 != h1[0] } : all
        return shown.map { OutlineItem(id: prefix + String($0.line), level: $0.level, text: $0.text) }
    }

    static func line(of id: String) -> Int? {
        id.hasPrefix(prefix) ? Int(id.dropFirst(prefix.count)) : nil
    }

    private static func blockState(after line: String, from state: BlockState) -> BlockState {
        MarkdownSyntax.line(line, state: state).1
    }

    private static let atx = try! NSRegularExpression(pattern: #"^ {0,3}(#{1,6})[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*$"#)

    /// Heading text without inline markup.
    static func plain(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[*_`~]"#, with: "", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }
}
