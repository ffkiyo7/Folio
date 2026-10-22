import SwiftUI

/// Subsequence matching for ⌘P (QuickOpen board): case-insensitive, fewer gaps and earlier hits rank higher.
enum Fuzzy {
    /// Character offsets of the matched characters, or nil when `query` is not a subsequence of `text`.
    /// An empty query matches with no hits.
    static func match(_ text: String, _ query: String) -> [Int]? {
        let q = Array(query.lowercased())
        guard !q.isEmpty else { return [] }
        var hits: [Int] = []
        var j = 0
        for (i, ch) in text.lowercased().enumerated() where j < q.count {
            if ch == q[j] {
                hits.append(i)
                j += 1
            }
        }
        return j == q.count ? hits : nil
    }

    static func score(_ hits: [Int]) -> Double {
        guard let first = hits.first, let last = hits.last else { return 0 }
        return Double(last - first) + Double(first) * 0.5
    }

    /// `text` with the hit characters bold in the accent color.
    static func highlighted(_ text: String, _ hits: [Int], color: Color) -> AttributedString {
        let set = Set(hits)
        var out = AttributedString()
        for (i, ch) in text.enumerated() {
            var part = AttributedString(String(ch))
            if set.contains(i) {
                part.inlinePresentationIntent = .stronglyEmphasized
                part.foregroundColor = color
            }
            out += part
        }
        return out
    }
}

/// Headings of a Markdown source, in document order, the way markdown-it numbers them.
struct DocHeading: Hashable, Sendable {
    let level: Int
    let text: String
    /// Position among all headings, for jumping to it (":h<index>").
    let index: Int
}

enum HeadingIndex {
    nonisolated static func headings(in source: String) -> [DocHeading] {
        var result: [DocHeading] = []
        var fence: String?
        var previous: String?
        var lines = source.components(separatedBy: .newlines)[...]

        // Front matter is not part of the document.
        if lines.first == "---", let end = lines.dropFirst().firstIndex(where: { $0 == "---" || $0 == "..." }) {
            lines = lines[(end + 1)...]
        }

        for raw in lines {
            var line = Substring(raw)
            while line.hasPrefix(">") { line = line.dropFirst().drop(while: { $0 == " " }) } // headings in quotes
            let trimmed = line.drop(while: { $0 == " " })
            let indent = line.count - trimmed.count

            if indent <= 3, trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let marker = String(trimmed.prefix(3))
                if fence == nil { fence = marker } else if fence == marker { fence = nil }
                previous = nil
                continue
            }
            if fence != nil { continue }

            if indent <= 3, trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" }).count
                let rest = trimmed.dropFirst(hashes)
                if hashes <= 6, rest.isEmpty || rest.first == " " || rest.first == "\t" {
                    var text = rest.trimmingCharacters(in: .whitespaces)
                    // Closing hashes: "## Title ##".
                    if let r = text.range(of: #"\s+#+$"#, options: .regularExpression) { text.removeSubrange(r) }
                    if text.allSatisfy({ $0 == "#" }) { text = "" }
                    result.append(DocHeading(level: hashes, text: plain(text), index: result.count))
                    previous = nil
                    continue
                }
            }
            // Setext: a paragraph line underlined with === or ---.
            if indent <= 3, let prev = previous, !trimmed.isEmpty,
               trimmed.allSatisfy({ $0 == "=" || $0 == " " }) || trimmed.allSatisfy({ $0 == "-" || $0 == " " }) {
                let marks = trimmed.filter { $0 != " " }
                if !marks.isEmpty, marks.allSatisfy({ $0 == marks.first }) {
                    result.append(DocHeading(level: marks.first == "=" ? 1 : 2, text: plain(prev), index: result.count))
                    previous = nil
                    continue
                }
            }
            let isPlainLine = !trimmed.isEmpty && !trimmed.hasPrefix("-") && !trimmed.hasPrefix("*") && !trimmed.hasPrefix("|") && indent <= 3
            previous = isPlainLine ? trimmed.trimmingCharacters(in: .whitespaces) : nil
        }
        return result
    }

    /// Strips the common inline markup so the heading reads like the rendered one.
    nonisolated static func plain(_ text: String) -> String {
        var s = text
        s = s.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        for marker in ["**", "__", "`", "~~"] { s = s.replacingOccurrences(of: marker, with: "") }
        return s.trimmingCharacters(in: .whitespaces)
    }
}
