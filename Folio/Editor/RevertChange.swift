import AppKit
import SwiftUI

/// 单独撤回一处 (docs/editing-spec.md §1.4, Agent board): a click on a change bar shows what those lines were, and
/// puts back just that change.
nonisolated enum RevertChange {
    struct Change: Equatable, Sendable {
        /// The buffer lines the change covers; empty where lines were only taken out (they go back at its start).
        var new: Range<Int>
        /// What was there before.
        var old: [String]
    }

    /// The change that buffer line `line` is part of, against `old`. A removal is found from the line above it,
    /// where its mark is drawn.
    static func change(from old: String, to new: String, at line: Int) -> Change? {
        let a = Merge3.lines(old), b = Merge3.lines(new)
        var deleted: [Int] = [], inserted: [Int] = []
        var lastNew = -1
        var found: Change?
        func flush() {
            defer { deleted = []; inserted = [] }
            guard found == nil, !deleted.isEmpty || !inserted.isEmpty else { return }
            let hit = inserted.isEmpty ? max(0, lastNew) == line : inserted.contains(line)
            guard hit else { return }
            let range = inserted.isEmpty ? (lastNew + 1)..<(lastNew + 1) : inserted[0]..<(inserted[inserted.count - 1] + 1)
            found = Change(new: range, old: deleted.map { String(a[$0]) })
        }
        for op in LineDiff.ops(a, b) {
            switch op {
            case .same(_, let j):
                flush()
                lastNew = j
            case .delete(let i): deleted.append(i)
            case .insert(let j): inserted.append(j)
            }
            if found != nil { break }
        }
        flush()
        return found
    }

    /// The edit that puts `change` back in `text` (UTF-16 ranges, for the editor).
    static func edit(_ change: Change, in text: String) -> TextEdit {
        let ns = text as NSString
        let lines = Merge3.lines(text)
        func offset(ofLine n: Int) -> Int {
            var o = 0
            for l in lines.prefix(n) { o += l.utf16.count + 1 }
            return min(o, ns.length)
        }
        let start = offset(ofLine: change.new.lowerBound)
        if change.new.isEmpty {
            // Removed lines come back before line `start` (or at the end, after a final line without a break).
            let atEnd = change.new.lowerBound >= lines.count
            let body = change.old.joined(separator: "\n")
            let replacement = atEnd ? (ns.length > 0 && !text.hasSuffix("\n") ? "\n" : "") + body : body + "\n"
            return TextEdit(range: NSRange(location: atEnd ? ns.length : start, length: 0), replacement: replacement,
                            selection: NSRange(location: atEnd ? ns.length : start, length: 0))
        }
        let isLast = change.new.upperBound >= lines.count
        var end = offset(ofLine: change.new.upperBound)
        if change.old.isEmpty {
            // Added lines go, with their line breaks.
            if isLast && start > 0 { return TextEdit(range: NSRange(location: start - 1, length: ns.length - start + 1), replacement: "",
                                                     selection: NSRange(location: start - 1, length: 0)) }
            return TextEdit(range: NSRange(location: start, length: end - start), replacement: "", selection: NSRange(location: start, length: 0))
        }
        if !isLast || end > start { end = max(start, end - (isLast ? 0 : 1)) }
        let replacement = change.old.joined(separator: "\n")
        return TextEdit(range: NSRange(location: start, length: end - start), replacement: replacement,
                        selection: NSRange(location: start, length: 0))
    }
}

/// The little window over a change bar: the lines as they were, and 撤回这一处.
enum ChangePeek {
    private static var current: NSPopover?

    static func show(_ title: String, old: [String], relativeTo rect: NSRect, of view: NSView, revert: @escaping () -> Void) {
        current?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        let close: () -> Void = { [weak popover] in popover?.close() }
        popover.contentViewController = NSHostingController(rootView: ChangePeekView(title: title, old: old, revert: {
            revert()
            close()
        }, done: close))
        current = popover
        popover.show(relativeTo: rect, of: view, preferredEdge: .maxX)
    }
}

private struct ChangePeekView: View {
    let title: String
    let old: [String]
    let revert: () -> Void
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            ScrollView {
                Text(old.isEmpty ? "（这几行是新加的）" : old.joined(separator: "\n"))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(old.isEmpty ? .secondary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxHeight: 220)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Spacer()
                Button("好", action: done)
                    .keyboardShortcut(.cancelAction)
                Button("撤回这一处", action: revert)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(width: 360)
    }
}
