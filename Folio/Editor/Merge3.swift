import Foundation

/// Line-based three-way merge on top of LineDiff (docs/editing-spec.md §3): `base` is the text both sides started
/// from, `ours` the editor's buffer, `theirs` what is on disk now. Changes to different lines are combined; two
/// changes to the same lines (or two insertions at the same place) are a conflict, unless they are the same change.
nonisolated enum Merge3 {
    enum Result: Equatable, Sendable {
        /// The combined text, and the line ranges in it that came from `theirs`.
        case merged(String, theirs: [Range<Int>])
        case conflict
    }

    /// Base lines `start..<end` replaced by `lines`.
    struct Hunk: Equatable, Sendable {
        var start: Int
        var end: Int
        var lines: [Substring]
    }

    static func merge(base: String, ours: String, theirs: String) -> Result {
        let b = lines(base), o = lines(ours), t = lines(theirs)
        let mine = hunks(b, o), other = hunks(b, t)
        var out: [Substring] = []
        var fromTheirs: [Range<Int>] = []
        var pos = 0
        var i = 0, j = 0

        func take(_ hunk: Hunk, theirs: Bool) -> Bool {
            guard hunk.start >= pos else { return false }
            out += b[pos..<hunk.start]
            if theirs && !hunk.lines.isEmpty { fromTheirs.append(out.count..<(out.count + hunk.lines.count)) }
            out += hunk.lines
            pos = hunk.end
            return true
        }

        while i < mine.count || j < other.count {
            if i < mine.count && j < other.count {
                let a = mine[i], c = other[j]
                if a == c {
                    guard take(a, theirs: false) else { return .conflict }
                    i += 1
                    j += 1
                } else if conflicts(a, c) {
                    return .conflict
                } else if precedes(a, c) {
                    guard take(a, theirs: false) else { return .conflict }
                    i += 1
                } else {
                    guard take(c, theirs: true) else { return .conflict }
                    j += 1
                }
            } else if i < mine.count {
                guard take(mine[i], theirs: false) else { return .conflict }
                i += 1
            } else {
                guard take(other[j], theirs: true) else { return .conflict }
                j += 1
            }
        }
        out += b[pos...]
        return .merged(out.joined(separator: "\n"), theirs: fromTheirs)
    }

    /// Lines split on "\n"; a final line break leaves an empty last line, so joining gives the text back.
    static func lines(_ text: String) -> [Substring] {
        text.split(separator: "\n", omittingEmptySubsequences: false)
    }

    /// The changes from `old` to `new`, in order.
    static func hunks(_ old: [Substring], _ new: [Substring]) -> [Hunk] {
        var hunks: [Hunk] = []
        var cursor = 0
        var current: Hunk?
        func flush() {
            if let current { hunks.append(current) }
            current = nil
        }
        for op in LineDiff.ops(old, new) {
            switch op {
            case .same(let i, _):
                flush()
                cursor = i + 1
            case .delete:
                if current == nil { current = Hunk(start: cursor, end: cursor, lines: []) }
                current!.end += 1
            case .insert(let j):
                if current == nil { current = Hunk(start: cursor, end: cursor, lines: []) }
                current!.lines.append(new[j])
            }
        }
        flush()
        return hunks
    }

    /// Whether two changes touch the same base lines. Changes that only meet at an edge don't.
    static func conflicts(_ a: Hunk, _ b: Hunk) -> Bool {
        let aEmpty = a.start == a.end, bEmpty = b.start == b.end
        switch (aEmpty, bEmpty) {
        case (true, true): return a.start == b.start
        case (true, false): return b.start < a.start && a.start < b.end
        case (false, true): return a.start < b.start && b.start < a.end
        case (false, false): return a.start < b.end && b.start < a.end
        }
    }

    /// Which of two changes that don't conflict comes first; an insertion goes before a change starting there.
    private static func precedes(_ a: Hunk, _ b: Hunk) -> Bool {
        if a.start != b.start { return a.start < b.start }
        return a.start == a.end
    }
}
