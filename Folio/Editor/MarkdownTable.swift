import Foundation

/// Editing a pipe table (docs/editing-spec.md §1.4, D11): Tab and ⇧Tab move between cells, ↩ adds a row (and
/// leaves the table from an empty one), and the columns are lined up once the caret leaves the table, by changing
/// the spaces in it and nothing else. Pure functions over UTF-16 ranges, like MarkdownEditing.
nonisolated enum MarkdownTable {
    struct Table: Equatable {
        /// The table's lines, without the last line break.
        var range: NSRange
        var lines: [String]
        /// Index of the |---|---| row (always 1).
        var delimiter: Int { 1 }
    }

    // MARK: Finding the table

    private static func isRow(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("|") && t.count > 1
    }

    static func isDelimiter(_ line: String) -> Bool {
        let cells = cells(line)
        return isRow(line) && !cells.isEmpty && cells.allSatisfy { cell in
            let c = cell.trimmingCharacters(in: .whitespaces)
            guard c.count >= 1 else { return false }
            let core = c.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return !core.isEmpty && core.allSatisfy { $0 == "-" } && c.filter({ $0 == ":" }).count <= 2
        }
    }

    /// The table the line at `location` is part of: rows starting with "|", the second being |---|.
    static func table(_ text: NSString, at location: Int) -> Table? {
        let here = MarkdownEditing.lineRange(text, at: location)
        guard isRow(text.substring(with: here)), !MarkdownEditing.inFence(text, before: here.location) else { return nil }
        var first = here
        while first.location > 0 {
            let prev = MarkdownEditing.lineRange(text, at: first.location - 1)
            guard isRow(text.substring(with: prev)) else { break }
            first = prev
        }
        var last = here
        while NSMaxRange(last) < text.length {
            let next = MarkdownEditing.lineRange(text, at: NSMaxRange(last) + 1)
            guard next.location > NSMaxRange(last), isRow(text.substring(with: next)) else { break }
            last = next
        }
        let range = NSRange(location: first.location, length: NSMaxRange(last) - first.location)
        let lines = text.substring(with: range).components(separatedBy: "\n")
        guard lines.count >= 2, isDelimiter(lines[1]) else { return nil }
        return Table(range: range, lines: lines)
    }

    // MARK: Cells

    /// The cells of a row, between its pipes; an escaped `\|` or one in a code span stays in its cell.
    static func cells(_ line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") && !t.hasSuffix("\\|") { t.removeLast() }
        var cells: [String] = []
        var current = ""
        var code = false
        var escaped = false
        for ch in t {
            if escaped { current.append(ch); escaped = false; continue }
            if ch == "\\" { current.append(ch); escaped = true; continue }
            if ch == "`" { code.toggle() }
            if ch == "|" && !code {
                cells.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        cells.append(current)
        return cells
    }

    /// Columns as wide as their widest cell, CJK counting double.
    static func width(_ s: String) -> Int {
        s.unicodeScalars.reduce(0) { n, u in
            let v = u.value
            if u.properties.generalCategory == .nonspacingMark || u.properties.generalCategory == .enclosingMark { return n }
            let wide = (0x1100...0x115F).contains(v) || (0x2E80...0xA4CF).contains(v) || (0xAC00...0xD7A3).contains(v)
                || (0xF900...0xFAFF).contains(v) || (0xFE30...0xFE4F).contains(v) || (0xFF00...0xFF60).contains(v)
                || (0xFFE0...0xFFE6).contains(v) || (0x1F300...0x1FAFF).contains(v) || (0x20000...0x3FFFD).contains(v)
            return n + (wide ? 2 : 1)
        }
    }

    /// The table with its columns lined up. Only spaces change: rows keep their pipes and cells their text. A
    /// table whose rows don't all have the same number of cells is left as written: lining it up would add
    /// columns to the header.
    static func aligned(_ lines: [String]) -> [String] {
        let rows = lines.map { cells($0).map { $0.trimmingCharacters(in: .whitespaces) } }
        let columns = rows.first?.count ?? 0
        guard columns > 0, rows.allSatisfy({ $0.count == columns }) else { return lines }
        var widths = [Int](repeating: 3, count: columns)
        for (i, row) in rows.enumerated() where i != 1 {
            for (c, cell) in row.enumerated() { widths[c] = max(widths[c], width(cell)) }
        }
        let indent = String(lines[0].prefix { $0 == " " })
        return rows.enumerated().map { i, row in
            var out: [String] = []
            for c in 0..<columns {
                let cell = c < row.count ? row[c] : ""
                if i == 1 {
                    let left = cell.hasPrefix(":"), right = cell.hasSuffix(":") && cell.count > 1
                    let dashes = String(repeating: "-", count: widths[c] - (left ? 1 : 0) - (right ? 1 : 0))
                    out.append((left ? ":" : "") + dashes + (right ? ":" : ""))
                } else {
                    out.append(cell + String(repeating: " ", count: widths[c] - width(cell)))
                }
            }
            return indent + "| " + out.joined(separator: " | ") + " |"
        }
    }

    /// Auto-aligning a table wider than the 80-character editor column wraps delimiter rows across many lines
    /// and makes wide Markdown tables unreadable; leave those tables compact as written.
    static let maxAutoAlignWidth = 80

    /// Lining up the table at `location`; nil when it already is, exceeds `maxWidth`, or isn't a table.
    static func align(_ text: NSString, at location: Int, selection: NSRange, maxWidth: Int? = maxAutoAlignWidth) -> TextEdit? {
        guard let table = table(text, at: location) else { return nil }
        let new = aligned(table.lines)
        guard new != table.lines else { return nil }
        if let maxWidth, new.contains(where: { width($0) > maxWidth }) { return nil }
        let joined = new.joined(separator: "\n")
        let shift = joined.utf16.count - table.range.length
        var sel = selection
        if sel.location > NSMaxRange(table.range) { sel.location += shift }
        else if sel.location > table.range.location { sel = NSRange(location: min(sel.location, table.range.location + joined.utf16.count), length: 0) }
        return TextEdit(range: table.range, replacement: joined, selection: sel)
    }

    // MARK: Moving and adding rows

    /// The cells of the row at `line` as UTF-16 ranges in the text, trimmed of spaces.
    private static func cellRanges(_ text: NSString, line: NSRange) -> [NSRange] {
        let s = text.substring(with: line) as NSString
        var pipes: [Int] = []
        var code = false
        var i = 0
        while i < s.length {
            let c = s.character(at: i)
            if c == 0x5C { i += 2; continue } // backslash
            if c == 0x60 { code.toggle() }
            if c == 0x7C && !code { pipes.append(i) }
            i += 1
        }
        guard pipes.count >= 2 else { return [] }
        var out: [NSRange] = []
        for k in 0..<(pipes.count - 1) {
            var a = pipes[k] + 1, b = pipes[k + 1]
            while a < b && s.character(at: a) == 0x20 { a += 1 }
            while b > a && s.character(at: b - 1) == 0x20 { b -= 1 }
            out.append(NSRange(location: line.location + a, length: b - a))
        }
        return out
    }

    /// Tab / ⇧Tab: the next or previous cell, its text selected; Tab past the last cell adds a row.
    static func tab(_ text: NSString, selection: NSRange, back: Bool) -> TextEdit? {
        guard let table = table(text, at: selection.location) else { return nil }
        var rows: [[NSRange]] = []
        var at = table.range.location
        for (i, line) in table.lines.enumerated() {
            let r = NSRange(location: at, length: line.utf16.count)
            rows.append(i == table.delimiter ? [] : cellRanges(text, line: r))
            at += line.utf16.count + 1
        }
        let flat = rows.flatMap { $0 }
        guard !flat.isEmpty else { return nil }
        let caret = selection.location
        // The cell the caret is in: the last one starting at or before it (the pipe before it counts as in).
        let current = flat.lastIndex { $0.location - 2 <= caret } ?? 0
        let target = current + (back ? -1 : 1)
        if target >= 0 && target < flat.count {
            return TextEdit(range: NSRange(location: caret, length: 0), replacement: "", selection: flat[target])
        }
        if back { return nil }
        return addRow(text, table: table, after: table.lines.count - 1)
    }

    /// ↩ in a row: a new empty row below it, the caret in its first cell. In an empty last row: the row goes and the
    /// caret leaves the table.
    static func newline(_ text: NSString, selection: NSRange) -> TextEdit? {
        guard selection.length == 0, let table = table(text, at: selection.location) else { return nil }
        let lineRange = MarkdownEditing.lineRange(text, at: selection.location)
        var index = 0
        var at = table.range.location
        for (i, line) in table.lines.enumerated() {
            if at == lineRange.location { index = i; break }
            at += line.utf16.count + 1
        }
        let row = cells(table.lines[index]).map { $0.trimmingCharacters(in: .whitespaces) }
        if index == table.lines.count - 1, index > table.delimiter, row.allSatisfy(\.isEmpty) {
            return TextEdit(range: lineRange, replacement: "", selection: NSRange(location: lineRange.location, length: 0))
        }
        return addRow(text, table: table, after: max(index, table.delimiter))
    }

    private static func addRow(_ text: NSString, table: Table, after index: Int) -> TextEdit {
        let columns = max(1, cells(table.lines[0]).count)
        let indent = String(table.lines[0].prefix { $0 == " " })
        let row = indent + "|" + String(repeating: "  |", count: columns)
        var end = table.range.location
        for line in table.lines[...index] { end += line.utf16.count + 1 }
        end -= 1 // the end of row `index`, before its line break
        let caret = end + 1 + indent.utf16.count + 2
        return TextEdit(range: NSRange(location: end, length: 0), replacement: "\n" + row, selection: NSRange(location: caret, length: 0))
    }
}
