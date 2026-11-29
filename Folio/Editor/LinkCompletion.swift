import Foundation

/// Completion while typing Markdown (docs/editing-spec.md §1.4): after `](` the repository's files, relative to
/// this file; after a path's `#` that file's heading anchors; after an opening fence the code languages. The
/// editor shows them in the system completion list (Esc or ⌥Esc, as in any text view).
enum LinkCompletion {
    enum Context: Equatable {
        case path(String)
        /// The path written before "#", and what follows it.
        case heading(path: String, prefix: String)
        case language(String)
    }

    /// What is being typed at `caret` (UTF-16, within `line`), and the range it covers in the line.
    static func context(_ line: NSString, caret: Int) -> (Context, NSRange)? {
        let before = line.substring(to: min(caret, line.length))
        if let m = fence.firstMatch(in: before, range: NSRange(location: 0, length: (before as NSString).length)) {
            let r = m.range(at: 2)
            return (.language((before as NSString).substring(with: r)), r)
        }
        // The last "](" with nothing that ends a link target between it and the caret.
        let ns = before as NSString
        let open = ns.range(of: "](", options: .backwards)
        guard open.location != NSNotFound else { return nil }
        let start = NSMaxRange(open)
        let typed = ns.substring(from: start)
        guard !typed.contains(")"), !typed.contains(" "), !typed.contains("<") else { return nil }
        if let hash = typed.firstIndex(of: "#") {
            let path = String(typed[..<hash])
            let prefix = String(typed[typed.index(after: hash)...])
            let at = start + path.utf16.count + 1
            return (.heading(path: path, prefix: prefix), NSRange(location: at, length: prefix.utf16.count))
        }
        return (.path(typed), NSRange(location: start, length: typed.utf16.count))
    }

    private static let fence = try! NSRegularExpression(pattern: #"^\s{0,3}(```|~~~)([A-Za-z0-9_+#.-]*)$"#)

    /// Files under the repository as written from `folder`, best matches first: the name starting with what was
    /// typed, then the path containing it, nearer files before farther ones.
    static func paths(_ typed: String, files: [URL], folder: URL, limit: Int = 40) -> [String] {
        let q = (typed.removingPercentEncoding ?? typed).lowercased()
        var scored: [(Int, Int, String)] = []
        for url in files {
            let rel = PathLinks.relative(from: folder, to: url)
            let shown = (rel.removingPercentEncoding ?? rel).lowercased()
            let name = url.lastPathComponent.lowercased()
            let score: Int
            if q.isEmpty { score = 1 }
            else if shown.hasPrefix(q) { score = 0 }
            else if name.hasPrefix(q) { score = 1 }
            else if shown.contains(q) { score = 2 }
            else { continue }
            scored.append((score, rel.components(separatedBy: "/").count, rel))
        }
        scored.sort { ($0.0, $0.1, $0.2) < ($1.0, $1.1, $1.2) }
        return scored.prefix(limit).map(\.2)
    }

    /// The anchors the page gives a file's headings (markdown.js `slug`), with "-1", "-2" for repeats.
    static func anchors(_ text: String) -> [String] {
        var used: [String: Int] = [:]
        return SourceOutline.headings(text).map { h in
            let base = slug(h.text)
            let n = used[base, default: 0]
            used[base] = n + 1
            return n == 0 ? base : "\(base)-\(n)"
        }
    }

    static func slug(_ text: String) -> String {
        let kept = text.trimmingCharacters(in: .whitespaces).lowercased().unicodeScalars.filter { u in
            u.properties.isAlphabetic || u.properties.numericType != nil || u == " " || u == "\t" || u == "_" || u == "-"
                || u.properties.generalCategory == .nonspacingMark
        }
        let s = String(String.UnicodeScalarView(kept)).replacingOccurrences(of: "\\s+", with: "-", options: .regularExpression)
        return s.isEmpty ? "section" : s
    }

    static let languages = ["bash", "c", "cpp", "css", "diff", "go", "html", "java", "javascript", "json", "kotlin",
                            "markdown", "objectivec", "python", "ruby", "rust", "shell", "sql", "swift", "text", "toml",
                            "typescript", "xml", "yaml"]

    static func languages(_ prefix: String) -> [String] {
        languages.filter { $0.hasPrefix(prefix.lowercased()) }
    }
}
