import Foundation

/// 折叠 (docs/editing-spec.md §1.4): what a click on the triangle beside a line hides. A heading folds its section,
/// up to the next heading of the same or a higher level; a code fence, a comment block and the front matter fold
/// to their first line.
enum Folding {
    /// The lines that fold under `line`, or nil when it starts nothing foldable.
    static func range(_ lines: [String], at line: Int) -> Range<Int>? {
        guard line >= 0, line < lines.count else { return nil }
        let text = lines[line]
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if line == 0, trimmed == "---" {
            guard let end = lines.indices.dropFirst().first(where: { ["---", "..."].contains(lines[$0].trimmingCharacters(in: .whitespaces)) }) else { return nil }
            return nonEmpty(1..<(end + 1))
        }
        if inFence(lines, before: line) { return nil }
        if let fence = MarkdownEditing.fence(in: text) {
            let marker = fence.marker
            var j = line + 1
            while j < lines.count {
                let t = lines[j].trimmingCharacters(in: .whitespaces)
                if t.hasPrefix(marker) && t.allSatisfy({ $0 == marker.first }) { return nonEmpty((line + 1)..<(j + 1)) }
                j += 1
            }
            return nonEmpty((line + 1)..<lines.count)
        }
        if trimmed.hasPrefix("<!--") && !trimmed.contains("-->") {
            guard let end = lines.indices.dropFirst(line + 1).first(where: { lines[$0].contains("-->") }) else { return nil }
            return nonEmpty((line + 1)..<(end + 1))
        }
        guard let level = heading(text) else { return nil }
        var j = line + 1
        var fenced = false
        while j < lines.count {
            if MarkdownEditing.fence(in: lines[j]) != nil { fenced.toggle() }
            if !fenced, let l = heading(lines[j]), l <= level { break }
            j += 1
        }
        // Blank lines before the next heading stay, so a folded section still reads as one.
        var end = j
        while end > line + 1 && lines[end - 1].trimmingCharacters(in: .whitespaces).isEmpty { end -= 1 }
        return nonEmpty((line + 1)..<end)
    }

    private static func nonEmpty(_ r: Range<Int>) -> Range<Int>? { r.isEmpty ? nil : r }

    private static func heading(_ line: String) -> Int? {
        guard line.hasPrefix("#") else { return nil }
        let level = line.prefix { $0 == "#" }.count
        guard level <= 6, line.dropFirst(level).first == " " || line.count == level else { return nil }
        return level
    }

    private static func inFence(_ lines: [String], before line: Int) -> Bool {
        var open: String?
        for l in lines.prefix(line) {
            let t = l.trimmingCharacters(in: .whitespaces)
            if let o = open {
                if t.hasPrefix(o) && t.allSatisfy({ $0 == o.first }) { open = nil }
            } else if let f = MarkdownEditing.fence(in: l) {
                open = f.marker
            }
        }
        return open != nil
    }
}
