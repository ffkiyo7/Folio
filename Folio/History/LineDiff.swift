import Foundation

/// Line diff (Myers) shared by the timeline and compare. Swift works out which lines changed; the page only draws
/// the rows (tools/web/src/diff.js).
nonisolated enum LineDiff {
    /// Indices into the old and new lines.
    enum Op: Equatable, Sendable {
        case same(Int, Int)
        case delete(Int)
        case insert(Int)
    }

    struct Row: Equatable, Sendable {
        enum Kind: String, Sendable {
            case same, add, del
            /// A line on both sides that differs (aligned layout only).
            case change
        }
        var kind: Kind
        /// Line indices, 0-based; nil on the side the line is missing from.
        var old: Int?
        var new: Int?
    }

    /// Past this many differences the rest is shown as replaced wholesale, so a diff never takes long.
    static let maxEdits = 4000

    /// Lines as the page shows them (\n, \r\n or \r ends one); a final line break doesn't start another line.
    static func lines(_ text: String) -> [Substring] {
        // "\r\n" is one Character in Swift, so it is matched as itself, not as "\n".
        var lines = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }
        if lines.count > 1, lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    static func ops(_ old: [Substring], _ new: [Substring]) -> [Op] {
        // Lines become integers once, so the search compares numbers.
        var ids: [Substring: Int] = [:]
        func id(_ line: Substring) -> Int {
            if let known = ids[line] { return known }
            let next = ids.count
            ids[line] = next
            return next
        }
        let a = old.map(id)
        let b = new.map(id)

        var start = 0
        while start < a.count && start < b.count && a[start] == b[start] { start += 1 }
        var endA = a.count, endB = b.count
        while endA > start && endB > start && a[endA - 1] == b[endB - 1] {
            endA -= 1
            endB -= 1
        }

        var ops: [Op] = (0..<start).map { .same($0, $0) }
        let middle = myers(Array(a[start..<endA]), Array(b[start..<endB]))
            ?? (Array(0..<(endA - start)).map(Op.delete) + Array(0..<(endB - start)).map(Op.insert))
        for op in middle {
            switch op {
            case .same(let i, let j): ops.append(.same(i + start, j + start))
            case .delete(let i): ops.append(.delete(i + start))
            case .insert(let j): ops.append(.insert(j + start))
            }
        }
        for k in 0..<(a.count - endA) { ops.append(.same(endA + k, endB + k)) }
        return ops
    }

    /// The shortest edit script, or nil when it would take more than `maxEdits` edits.
    private static func myers(_ a: [Int], _ b: [Int]) -> [Op]? {
        let n = a.count, m = b.count
        if n == 0 { return (0..<m).map(Op.insert) }
        if m == 0 { return (0..<n).map(Op.delete) }
        let maxD = min(n + m, maxEdits)
        let offset = maxD + 1
        var v = [Int](repeating: 0, count: 2 * maxD + 3)
        // v before each round, for k in -(d+1)...(d+1): enough to walk back.
        var trace: [[Int]] = []
        for d in 0...maxD {
            trace.append(Array(v[(offset - d - 1)...(offset + d + 1)]))
            for k in stride(from: -d, through: d, by: 2) {
                var x = k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1]) ? v[offset + k + 1] : v[offset + k - 1] + 1
                var y = x - k
                while x < n && y < m && a[x] == b[y] {
                    x += 1
                    y += 1
                }
                v[offset + k] = x
                if x >= n && y >= m { return backtrack(trace, n: n, m: m) }
            }
        }
        return nil
    }

    private static func backtrack(_ trace: [[Int]], n: Int, m: Int) -> [Op] {
        var ops: [Op] = []
        var x = n, y = m
        for d in stride(from: trace.count - 1, through: 0, by: -1) {
            let v = trace[d]
            func at(_ k: Int) -> Int { v[k + d + 1] }
            let k = x - y
            let prevK = k == -d || (k != d && at(k - 1) < at(k + 1)) ? k + 1 : k - 1
            let prevX = at(prevK)
            let prevY = prevX - prevK
            while x > prevX && y > prevY {
                ops.append(.same(x - 1, y - 1))
                x -= 1
                y -= 1
            }
            if d > 0 {
                if x == prevX { ops.append(.insert(y - 1)) } else { ops.append(.delete(x - 1)) }
            }
            x = prevX
            y = prevY
        }
        return ops.reversed()
    }

    /// One column: unchanged lines, and at each change the removed lines, then the added ones.
    static func unified(_ ops: [Op]) -> [Row] {
        var rows: [Row] = []
        forEachRun(ops) { same in
            rows.append(Row(kind: .same, old: same.0, new: same.1))
        } changed: { deleted, inserted in
            rows += deleted.map { Row(kind: .del, old: $0, new: nil) }
            rows += inserted.map { Row(kind: .add, old: nil, new: $0) }
        }
        return rows
    }

    /// Two columns lined up: removed and added lines of one change share rows (as changed lines) as far as they
    /// go; the rest leave a gap on the other side.
    static func aligned(_ ops: [Op]) -> [Row] {
        var rows: [Row] = []
        forEachRun(ops) { same in
            rows.append(Row(kind: .same, old: same.0, new: same.1))
        } changed: { deleted, inserted in
            for i in 0..<max(deleted.count, inserted.count) {
                let old = i < deleted.count ? deleted[i] : nil
                let new = i < inserted.count ? inserted[i] : nil
                rows.append(Row(kind: old == nil ? .add : new == nil ? .del : .change, old: old, new: new))
            }
        }
        return rows
    }

    /// Lines added and removed.
    static func counts(_ ops: [Op]) -> (added: Int, removed: Int) {
        var added = 0, removed = 0
        for op in ops {
            switch op {
            case .insert: added += 1
            case .delete: removed += 1
            case .same: break
            }
        }
        return (added, removed)
    }

    /// Places where the versions differ: runs of changed lines.
    static func changeCount(_ ops: [Op]) -> Int {
        var count = 0
        forEachRun(ops) { _ in } changed: { _, _ in count += 1 }
        return count
    }

    private static func forEachRun(_ ops: [Op], same: ((Int, Int)) -> Void, changed: ([Int], [Int]) -> Void) {
        var deleted: [Int] = [], inserted: [Int] = []
        func flush() {
            if !deleted.isEmpty || !inserted.isEmpty { changed(deleted, inserted) }
            deleted = []
            inserted = []
        }
        for op in ops {
            switch op {
            case .same(let i, let j):
                flush()
                same((i, j))
            case .delete(let i): deleted.append(i)
            case .insert(let j): inserted.append(j)
            }
        }
        flush()
    }
}
