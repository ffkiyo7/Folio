import Foundation

/// One replacement in the buffer and where the selection goes after it. The editor applies each as one undoable
/// step.
nonisolated struct TextEdit: Equatable, Sendable {
    var range: NSRange
    var replacement: String
    var selection: NSRange
}

/// The Markdown typing aids (docs/editing-spec.md §1.3, §1.4): list continuation, indenting, wrapping a selection,
/// ⌘B / ⌘I / ⌘K, pasting a link, moving lines, closing a code fence, pairing brackets. Pure functions over the
/// text and the selection (UTF-16 ranges, as NSTextView uses), so they are tested without a view.
nonisolated enum MarkdownEditing {
    // MARK: Lines

    /// The line containing `location`, without its line break.
    static func lineRange(_ text: NSString, at location: Int) -> NSRange {
        let full = text.lineRange(for: NSRange(location: min(location, text.length), length: 0))
        return withoutBreak(text, full)
    }

    /// The lines the selection touches, line breaks included (the last one's, if any).
    static func linesRange(_ text: NSString, _ selection: NSRange) -> NSRange {
        var end = selection.location + selection.length
        // A selection that ends at the start of a line doesn't take that line.
        if selection.length > 0, end > 0, text.character(at: end - 1) == 0x0A { end -= 1 }
        return text.lineRange(for: NSRange(location: selection.location, length: max(0, end - selection.location)))
    }

    private static func withoutBreak(_ text: NSString, _ range: NSRange) -> NSRange {
        var r = range
        if r.length > 0, text.character(at: r.location + r.length - 1) == 0x0A { r.length -= 1 }
        return r
    }

    // MARK: Lists and quotes

    /// A list item's or quote's leading part.
    struct Marker: Equatable {
        var indent: String
        /// "- ", "1. ", "> " …, with the space after it.
        var marker: String
        /// "[ ] " or "[x] " after the marker.
        var task: String
        var isQuote: Bool
        var number: Int?
        var delimiter: Character?
        /// A quote written without the space after ">": `marker` has one added that the line doesn't have.
        var padded = false

        var length: Int { (indent + marker + task).utf16.count }
        /// How much of the line the marker takes up as written.
        var sourceLength: Int { length - (padded ? 1 : 0) }

        /// The marker for the next item: numbers count up, task boxes start empty.
        var next: String {
            var m = marker
            if let number, let delimiter {
                let spaces = String(marker.drop { $0.isNumber || $0 == delimiter })
                m = "\(number + 1)\(delimiter)" + spaces
            }
            return indent + m + (task.isEmpty ? "" : "[ ] ")
        }
    }

    private static let listPattern = try! NSRegularExpression(pattern: #"^([ \t]*)(?:([-*+])|(\d{1,9})([.)]))([ \t]+)(\[[ xX]\][ \t]+)?"#)
    private static let quotePattern = try! NSRegularExpression(pattern: #"^([ \t]*)((?:>[ \t]?)+)"#)

    static func marker(in line: String) -> Marker? {
        let ns = line as NSString
        let all = NSRange(location: 0, length: ns.length)
        if let m = listPattern.firstMatch(in: line, range: all) {
            func group(_ i: Int) -> String? {
                let r = m.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            let indent = group(1) ?? ""
            let space = group(5) ?? " "
            if let bullet = group(2) {
                return Marker(indent: indent, marker: bullet + space, task: group(6) ?? "", isQuote: false)
            }
            let digits = group(3) ?? "1", delimiter = Character(group(4) ?? ".")
            return Marker(indent: indent, marker: digits + String(delimiter) + space, task: group(6) ?? "", isQuote: false,
                          number: Int(digits), delimiter: delimiter)
        }
        if let m = quotePattern.firstMatch(in: line, range: all) {
            let indent = ns.substring(with: m.range(at: 1))
            var quote = ns.substring(with: m.range(at: 2))
            let padded = !quote.hasSuffix(" ")
            if padded { quote += " " }
            return Marker(indent: indent, marker: quote, task: "", isQuote: true, padded: padded)
        }
        return nil
    }

    /// ↩: continues a list item or quote, ends the list on an empty item, and closes a code fence just opened.
    /// Nil leaves the key to the text view.
    static func newline(_ text: NSString, selection: NSRange) -> TextEdit? {
        guard selection.length == 0 else { return nil }
        let caret = selection.location
        let line = lineRange(text, at: caret)
        let lineText = text.substring(with: line)

        if let fence = openingFence(text, line: line), caret == line.location + line.length {
            let indent = String(lineText.prefix { $0 == " " || $0 == "\t" })
            let insert = "\n" + indent + "\n" + indent + fence
            return TextEdit(range: selection, replacement: insert,
                            selection: NSRange(location: caret + 1 + indent.utf16.count, length: 0))
        }
        guard !inFence(text, before: line.location), let marker = marker(in: lineText),
              caret >= line.location + marker.length || (marker.isQuote && caret == line.location + line.length)
        else { return nil }
        // As written: a quote's marker has a space added that `>x` doesn't have.
        let content = (lineText as NSString).substring(from: min(marker.sourceLength, (lineText as NSString).length))
        if content.trimmingCharacters(in: .whitespaces).isEmpty && caret == line.location + line.length {
            // An empty item: the list (or quote) ends here.
            return TextEdit(range: line, replacement: "", selection: NSRange(location: line.location, length: 0))
        }
        let next = marker.isQuote ? marker.indent + marker.marker : marker.next
        let insert = "\n" + next
        return TextEdit(range: selection, replacement: insert, selection: NSRange(location: caret + insert.utf16.count, length: 0))
    }

    // MARK: Code fences

    private static let fencePattern = try! NSRegularExpression(pattern: #"^[ \t]{0,3}(`{3,}|~{3,})(.*)$"#)

    /// The fence a line opens or closes ("```" …), with what follows it.
    static func fence(in line: String) -> (marker: String, info: String)? {
        let ns = line as NSString
        guard let m = fencePattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (ns.substring(with: m.range(at: 1)), ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces))
    }

    /// Whether `location` (a line start) is inside a fenced code block.
    static func inFence(_ text: NSString, before location: Int) -> Bool {
        var open: String?
        var start = 0
        while start < location {
            let line = lineRange(text, at: start)
            let s = text.substring(with: line)
            if let f = fence(in: s) {
                if let o = open {
                    if f.marker.first == o.first && f.marker.count >= o.count && f.info.isEmpty { open = nil }
                } else {
                    open = f.marker
                }
            }
            let next = line.location + line.length + 1
            if next <= start { break }
            start = next
        }
        return open != nil
    }

    /// The closing fence for a line that opens a code block with nothing closing it yet.
    static func openingFence(_ text: NSString, line: NSRange) -> String? {
        let s = text.substring(with: line)
        guard let f = fence(in: s), !inFence(text, before: line.location) else { return nil }
        // Closed further down already: leave it.
        var start = line.location + line.length + 1
        while start <= text.length {
            let next = lineRange(text, at: start)
            if let g = fence(in: text.substring(with: next)), g.marker.first == f.marker.first,
               g.marker.count >= f.marker.count, g.info.isEmpty {
                return nil
            }
            if next.location + next.length >= text.length { break }
            start = next.location + next.length + 1
        }
        return f.marker
    }

    // MARK: Indenting

    /// What one level of indentation is in this file: a tab where lines start with tabs, else the smallest run of
    /// spaces lines start with (two when nothing is indented yet).
    static func indentUnit(_ text: String) -> String {
        var tabs = 0, spaced = 0
        var smallest = Int.max
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.first == "\t" {
                tabs += 1
            } else if line.first == " " {
                let n = line.prefix { $0 == " " }.count
                if n < line.count {
                    spaced += 1
                    smallest = min(smallest, n)
                }
            }
        }
        if tabs > spaced { return "\t" }
        return String(repeating: " ", count: smallest == Int.max ? 2 : min(max(smallest, 2), 4))
    }

    /// ⇥ / ⇧⇥. In a list item the item and its children move a level; across several lines each line does; inside
    /// a code block and elsewhere ⇥ inserts one level at the caret.
    static func indent(_ text: NSString, selection: NSRange, outdent: Bool, unit: String) -> TextEdit? {
        let first = lineRange(text, at: selection.location)
        let firstLine = text.substring(with: first)
        let multiline = linesRange(text, selection).length > first.length + 1
        let codeBlock = inFence(text, before: first.location)
        let isItem = !codeBlock && marker(in: firstLine).map { !$0.isQuote } == true

        guard outdent || multiline || isItem else {
            return TextEdit(range: selection, replacement: unit,
                            selection: NSRange(location: selection.location + unit.utf16.count, length: 0))
        }
        var block = linesRange(text, selection)
        if isItem && !multiline { block = itemWithChildren(text, line: first) }
        let original = text.substring(with: block)
        var lines = original.components(separatedBy: "\n")
        let trailingBreak = original.hasSuffix("\n")
        if trailingBreak { lines.removeLast() }
        var firstShift = 0
        for (i, line) in lines.enumerated() where !(line.isEmpty && lines.count > 1) {
            let changed: String
            if outdent {
                changed = removingIndent(line, unit: unit)
            } else {
                changed = unit + line
            }
            if i == 0 { firstShift = changed.utf16.count - line.utf16.count }
            lines[i] = changed
        }
        let replaced = lines.joined(separator: "\n") + (trailingBreak ? "\n" : "")
        guard replaced != original else { return nil }
        let delta = replaced.utf16.count - original.utf16.count
        let newSelection: NSRange
        if selection.length == 0 {
            newSelection = NSRange(location: max(first.location, selection.location + firstShift), length: 0)
        } else {
            newSelection = NSRange(location: block.location, length: max(0, block.length + delta - (trailingBreak ? 1 : 0)))
        }
        return TextEdit(range: block, replacement: replaced, selection: newSelection)
    }

    private static func removingIndent(_ line: String, unit: String) -> String {
        if line.hasPrefix("\t") { return String(line.dropFirst()) }
        let width = unit == "\t" ? 4 : unit.count
        let spaces = line.prefix { $0 == " " }.count
        return String(line.dropFirst(min(spaces, width)))
    }

    /// A list item's line and the lines under it indented further (its children and continuation lines).
    private static func itemWithChildren(_ text: NSString, line: NSRange) -> NSRange {
        let own = leadingWidth(text.substring(with: line))
        var end = line.location + line.length
        var start = end + 1
        while start < text.length {
            let next = lineRange(text, at: start)
            let s = text.substring(with: next)
            if s.trimmingCharacters(in: .whitespaces).isEmpty || leadingWidth(s) <= own { break }
            end = next.location + next.length
            start = end + 1
        }
        let breakEnd = end < text.length ? end + 1 : end
        return NSRange(location: line.location, length: breakEnd - line.location)
    }

    private static func leadingWidth(_ line: String) -> Int {
        line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    // MARK: Wrapping and toggling

    static let wrappers: [String: String] = ["*": "*", "_": "_", "`": "`", "~": "~", "[": "]", "(": ")", "\"": "\""]

    /// Typing a wrapper with text selected puts it around the selection instead of replacing it.
    static func wrap(_ text: NSString, selection: NSRange, typed: String) -> TextEdit? {
        guard selection.length > 0, let close = wrappers[typed] else { return nil }
        let inner = text.substring(with: selection)
        return TextEdit(range: selection, replacement: typed + inner + close,
                        selection: NSRange(location: selection.location + typed.utf16.count, length: selection.length))
    }

    /// ⌘B ("**") and ⌘I ("*"): wraps the selection (or the word at the caret), or unwraps it when it already is.
    static func toggle(_ text: NSString, selection: NSRange, marker: String) -> TextEdit {
        var range = selection
        if range.length == 0 { range = word(text, at: selection.location) ?? selection }
        let m = marker.utf16.count
        let starsBefore = run(text, ending: range.location)
        let starsAfter = run(text, starting: range.location + range.length)
        let shared = min(starsBefore, starsAfter)
        let wrapped = marker == "**" ? shared >= 2 : shared % 2 == 1
        if wrapped {
            let outer = NSRange(location: range.location - m, length: range.length + 2 * m)
            return TextEdit(range: outer, replacement: text.substring(with: range),
                            selection: NSRange(location: outer.location, length: range.length))
        }
        let inner = text.substring(with: range)
        if inner.hasPrefix(marker) && inner.hasSuffix(marker) && inner.utf16.count >= 2 * m {
            let stripped = String(inner.dropFirst(marker.count).dropLast(marker.count))
            return TextEdit(range: range, replacement: stripped, selection: NSRange(location: range.location, length: stripped.utf16.count))
        }
        return TextEdit(range: range, replacement: marker + inner + marker,
                        selection: NSRange(location: range.location + m, length: range.length))
    }

    /// "*" characters right before `end`.
    private static func run(_ text: NSString, ending end: Int) -> Int {
        var n = 0
        while end - n - 1 >= 0 && text.character(at: end - n - 1) == 0x2A { n += 1 }
        return n
    }

    private static func run(_ text: NSString, starting start: Int) -> Int {
        var n = 0
        while start + n < text.length && text.character(at: start + n) == 0x2A { n += 1 }
        return n
    }

    /// The word around `location` (letters, digits, CJK), nil between words.
    static func word(_ text: NSString, at location: Int) -> NSRange? {
        func isWord(_ i: Int) -> Bool {
            guard i >= 0 && i < text.length, let scalar = Unicode.Scalar(text.character(at: i)) else { return false }
            return CharacterSet.alphanumerics.contains(scalar) || scalar == "_"
        }
        var start = location, end = location
        while isWord(start - 1) { start -= 1 }
        while isWord(end) { end += 1 }
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    /// ⌘K: "[text]()" with the caret in the parentheses; a selected URL becomes "[](url)" with the caret in the
    /// brackets.
    static func link(_ text: NSString, selection: NSRange) -> TextEdit {
        let inner = text.substring(with: selection)
        if isURL(inner) {
            return TextEdit(range: selection, replacement: "[](\(inner))", selection: NSRange(location: selection.location + 1, length: 0))
        }
        let replacement = "[\(inner)]()"
        let caret = selection.location + replacement.utf16.count - 1
        return TextEdit(range: selection, replacement: replacement,
                        selection: NSRange(location: selection.length == 0 ? selection.location + 1 : caret, length: 0))
    }

    /// Pasting a URL over selected text makes a link of it.
    static func pasteLink(_ text: NSString, selection: NSRange, pasted: String) -> TextEdit? {
        let url = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard selection.length > 0, isURL(url) else { return nil }
        let inner = text.substring(with: selection)
        guard !isURL(inner), !inner.contains("\n") else { return nil }
        let replacement = "[\(inner)](\(url))"
        return TextEdit(range: selection, replacement: replacement,
                        selection: NSRange(location: selection.location + replacement.utf16.count, length: 0))
    }

    static func isURL(_ s: String) -> Bool {
        guard !s.isEmpty, !s.contains(where: \.isWhitespace) else { return false }
        let lower = s.lowercased()
        return ["http://", "https://", "mailto:", "file://"].contains { lower.hasPrefix($0) } && s.count > 8
    }

    // MARK: Moving lines

    /// ⌥↑ / ⌥↓: the selected lines swap with the line above or below.
    static func moveLines(_ text: NSString, selection: NSRange, up: Bool) -> TextEdit? {
        var block = linesRange(text, selection)
        // The last line has no break of its own: give the swap one.
        let blockText = text.substring(with: block)
        if up {
            guard block.location > 0 else { return nil }
            let above = text.lineRange(for: NSRange(location: block.location - 1, length: 0))
            let aboveText = text.substring(with: above)
            var moved = blockText, other = aboveText
            if !moved.hasSuffix("\n") { moved += "\n"; other = String(other.dropLast()) }
            let range = NSRange(location: above.location, length: above.length + block.length)
            return TextEdit(range: range, replacement: moved + other,
                            selection: NSRange(location: selection.location - above.length, length: selection.length))
        } else {
            let end = block.location + block.length
            guard end < text.length else { return nil }
            let below = text.lineRange(for: NSRange(location: end, length: 0))
            var belowText = text.substring(with: below), moved = blockText
            if !belowText.hasSuffix("\n") { belowText += "\n"; moved = String(moved.dropLast()) }
            block.length += below.length
            return TextEdit(range: block, replacement: belowText + moved,
                            selection: NSRange(location: selection.location + belowText.utf16.count, length: selection.length))
        }
    }

    // MARK: Pairs

    private static let pairs: [String: String] = ["(": ")", "[": "]", "{": "}", "`": "`"]
    private static let closers: Set<String> = [")", "]", "}", "`"]

    /// Typing an opening bracket or backtick at a word boundary adds its partner; typing the partner when it is
    /// already next steps over it.
    static func autoPair(_ text: NSString, selection: NSRange, typed: String) -> TextEdit? {
        guard selection.length == 0 else { return nil }
        let caret = selection.location
        let next = caret < text.length ? text.substring(with: NSRange(location: caret, length: 1)) : ""
        let previous = caret > 0 ? text.substring(with: NSRange(location: caret - 1, length: 1)) : ""
        if closers.contains(typed) && next == typed && !(typed == "`" && previous == "`" && caret >= 2
            && text.substring(with: NSRange(location: caret - 2, length: 1)) == "`") {
            return TextEdit(range: NSRange(location: caret, length: 0), replacement: "", selection: NSRange(location: caret + 1, length: 0))
        }
        guard let close = pairs[typed] else { return nil }
        if typed == "`" && (previous == "`" || next == "`") { return nil }
        let free = next.isEmpty || next.rangeOfCharacter(from: .whitespacesAndNewlines) != nil || closers.contains(next)
            || [",", ".", ";", ":", "，", "。", "；", "："].contains(next)
        guard free else { return nil }
        return TextEdit(range: selection, replacement: typed + close, selection: NSRange(location: caret + 1, length: 0))
    }
}
