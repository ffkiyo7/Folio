import AppKit

/// Pasting formatted text from a web page, Notes or Mail into the Markdown source (docs/editing-spec.md §1.4):
/// headings, lists, links, bold, italic, code and tables become Markdown. Text without any of that is pasted as the
/// plain text it came with, and so is code copied from an editor (it arrives as HTML that only keeps the spacing).
/// ⌥⇧⌘V always pastes plain text.
nonisolated enum RichPaste {
    /// The pasteboard's formatted text as Markdown; nil when plain text serves as well.
    static func markdown(from pasteboard: NSPasteboard) -> String? {
        if let html = pasteboard.string(forType: .html) { return markdown(fromHTML: html) }
        for type in [NSPasteboard.PasteboardType.rtf, .rtfd] {
            guard let data = pasteboard.data(forType: type) else { continue }
            let kind: NSAttributedString.DocumentType = type == .rtf ? .rtf : .rtfd
            guard let attributed = try? NSAttributedString(data: data, options: [.documentType: kind], documentAttributes: nil),
                  let html = try? attributed.data(from: NSRange(location: 0, length: attributed.length),
                                                  documentAttributes: [.documentType: NSAttributedString.DocumentType.html]),
                  let text = String(data: html, encoding: .utf8) else { continue }
            return markdown(fromHTML: text)
        }
        return nil
    }

    private static let formatting = ["<h1", "<h2", "<h3", "<h4", "<h5", "<h6", "<strong", "<b>", "<b ", "<em", "<i>", "<i ",
                                     "<a ", "<ul", "<ol", "<li", "<table", "<blockquote", "<code", "<pre",
                                     "font-weight: bold", "font-weight:bold", "font-weight: 700", "font-weight:700",
                                     "font-style: italic", "font-style:italic"]

    static func markdown(fromHTML html: String) -> String? {
        let lower = html.lowercased()
        guard formatting.contains(where: lower.contains) else { return nil }
        // An editor's code: monospaced spans whose spacing only white-space: pre keeps.
        if lower.contains("white-space: pre") || lower.contains("white-space:pre") { return nil }
        guard let doc = try? XMLDocument(xmlString: html, options: [.documentTidyHTML]),
              let body = (try? doc.nodes(forXPath: "//body"))?.first ?? doc.rootElement() else { return nil }
        var out = Converter()
        out.blocks(body, prefix: "")
        let text = out.result.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Walks the HTML: blocks are joined by blank lines, inline content is collapsed like a browser would.
    private struct Converter {
        var result = ""

        mutating func emit(_ block: String) {
            let b = block.trimmingCharacters(in: .newlines)
            guard !b.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            if !result.isEmpty { result += "\n\n" }
            result += b
        }

        static let blockNames: Set<String> = ["p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "pre",
                                              "blockquote", "table", "hr", "section", "article", "header", "footer",
                                              "main", "figure", "dl", "dt", "dd"]

        static func name(_ n: XMLNode) -> String { (n.name ?? "").lowercased() }

        static func hasBlocks(_ n: XMLNode) -> Bool {
            (n.children ?? []).contains { $0.kind == .element && blockNames.contains(name($0)) }
        }

        mutating func blocks(_ node: XMLNode, prefix: String) {
            var inline: [XMLNode] = []
            func flush(_ c: inout Converter) {
                let text = Converter.inlineText(inline)
                if !text.isEmpty { c.emit(text) }
                inline = []
            }
            for child in node.children ?? [] {
                let n = Self.name(child)
                if child.kind == .element && Self.blockNames.contains(n) {
                    flush(&self)
                    block(child)
                } else if !["script", "style", "head", "title", "meta"].contains(n) {
                    inline.append(child)
                }
            }
            flush(&self)
        }

        mutating func block(_ el: XMLNode) {
            let n = Self.name(el)
            switch n {
            case "h1", "h2", "h3", "h4", "h5", "h6":
                emit(String(repeating: "#", count: Int(String(n.last!)) ?? 1) + " " + Self.inlineText(el.children ?? []))
            case "ul", "ol":
                emit(Self.list(el, ordered: n == "ol", indent: ""))
            case "pre":
                let code = el.stringValue ?? ""
                let fence = code.contains("```") ? "~~~" : "```"
                emit(fence + "\n" + code.trimmingCharacters(in: .newlines) + "\n" + fence)
            case "blockquote":
                var inner = Converter()
                inner.blocks(el, prefix: "")
                emit(inner.result.split(separator: "\n", omittingEmptySubsequences: false)
                    .map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n"))
            case "table":
                emit(Self.table(el))
            case "hr":
                emit("---")
            default:
                if Self.hasBlocks(el) { blocks(el, prefix: "") } else { emit(Self.inlineText(el.children ?? [])) }
            }
        }

        static func list(_ el: XMLNode, ordered: Bool, indent: String) -> String {
            var lines: [String] = []
            var number = 1
            for li in (el.children ?? []) where name(li) == "li" {
                let marker = ordered ? "\(number). " : "- "
                number += 1
                var text: [XMLNode] = []
                var nested: [String] = []
                for c in li.children ?? [] {
                    let n = name(c)
                    if n == "ul" || n == "ol" {
                        nested.append(list(c, ordered: n == "ol", indent: indent + String(repeating: " ", count: marker.count)))
                    } else if n == "p" || n == "div" {
                        text += c.children ?? []
                        text.append(XMLNode.text(withStringValue: " ") as! XMLNode)
                    } else {
                        text.append(c)
                    }
                }
                lines.append(indent + marker + inlineText(text))
                lines += nested
            }
            return lines.joined(separator: "\n")
        }

        static func table(_ el: XMLNode) -> String {
            let rows = ((try? el.nodes(forXPath: ".//tr")) ?? []).map { tr in
                (tr.children ?? []).filter { ["td", "th"].contains(name($0)) }
                    .map { inlineText($0.children ?? []).replacingOccurrences(of: "|", with: "\\|") }
            }.filter { !$0.isEmpty }
            guard let header = rows.first else { return "" }
            let columns = rows.map(\.count).max() ?? header.count
            let pad = { (r: [String]) in r + [String](repeating: "", count: columns - r.count) }
            var lines = ["| " + pad(header).joined(separator: " | ") + " |",
                         "|" + String(repeating: " --- |", count: columns)]
            lines += rows.dropFirst().map { "| " + pad($0).joined(separator: " | ") + " |" }
            return MarkdownTable.aligned(lines).joined(separator: "\n")
        }

        /// Inline nodes as Markdown on one line (line breaks only from <br>).
        static func inlineText(_ nodes: [XMLNode]) -> String {
            var s = ""
            for n in nodes { s += inline(n) }
            let collapsed = s.replacingOccurrences(of: "[ \\t\\r\\n]+", with: " ", options: .regularExpression)
                .replacingOccurrences(of: " ?\u{2028} ?", with: "\n", options: .regularExpression)
            return collapsed.trimmingCharacters(in: .whitespaces)
        }

        static func wrap(_ inner: String, _ marker: String) -> String {
            let t = inner.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { return inner }
            let lead = inner.hasPrefix(" ") ? " " : "", trail = inner.hasSuffix(" ") ? " " : ""
            return lead + marker + t + marker + trail
        }

        static func inline(_ n: XMLNode) -> String {
            if n.kind == .text { return n.stringValue ?? "" }
            guard n.kind == .element else { return "" }
            let inner = (n.children ?? []).map(inline).joined()
            let el = n as? XMLElement
            let style = (el?.attribute(forName: "style")?.stringValue ?? "").lowercased().replacingOccurrences(of: " ", with: "")
            switch name(n) {
            case "br": return "\u{2028}"
            case "strong", "b": return wrap(inner, "**")
            case "em", "i": return wrap(inner, "*")
            case "code", "kbd", "tt": return "`" + (n.stringValue ?? "") + "`"
            case "a":
                guard let href = el?.attribute(forName: "href")?.stringValue, !href.isEmpty, !href.hasPrefix("javascript:") else { return inner }
                let text = inner.trimmingCharacters(in: .whitespaces)
                return text.isEmpty || text == href ? "<\(href)>" : "[\(text)](\(href))"
            case "img":
                guard let src = el?.attribute(forName: "src")?.stringValue, src.hasPrefix("http") else { return "" }
                return "![\(el?.attribute(forName: "alt")?.stringValue ?? "")](\(src))"
            case "script", "style": return ""
            default:
                var s = inner
                if style.contains("font-weight:bold") || style.contains("font-weight:700") { s = wrap(s, "**") }
                if style.contains("font-style:italic") { s = wrap(s, "*") }
                return s
            }
        }
    }
}
