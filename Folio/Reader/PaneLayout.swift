import Foundation

/// The arithmetic of side-by-side panes: widths as shares of the reading area, where a drop lands, and divider
/// drags. Kept free of views so it can be unit tested.
nonisolated enum PaneLayout {
    static let maxPanes = 4
    static let minWidth: Double = 320
    /// Where a drop opens a new pane beside a pane: its right half opens one after it, its left quarter one before
    /// it. The quarter between replaces its file.
    static let trailingShare: Double = 0.5
    static let leadingShare: Double = 0.25

    /// The side columns that show beside the reading area.
    struct Columns: Equatable {
        var sidebar: Bool
        var inspector: Bool
    }

    /// The reading area of a window with `panes` panes is never narrower than this; one pane gets a little more
    /// than a split pane's minimum.
    static func minReadingWidth(panes: Int) -> Double {
        max(Double(max(panes, 1)) * minWidth, 400)
    }

    /// Which side columns fit in a window `width` wide beside a reading area `reading` wide; nil for a column the
    /// user has hidden. As the window narrows the right column goes first, then the sidebar.
    static func columns(width: Double, reading: Double, sidebar: Double?, inspector: Double?) -> Columns {
        let showsSidebar = sidebar.map { width >= reading + $0 } ?? false
        let showsInspector = inspector.map { width >= reading + $0 + (sidebar ?? 0) } ?? false
        return Columns(sidebar: showsSidebar, inspector: showsInspector && (sidebar == nil || showsSidebar))
    }

    enum DropZone: Equatable {
        /// Show the file in the pane at this index.
        case replace(Int)
        /// Open a new pane at this index; the pane there and those after it move right.
        case insert(Int)
    }

    static func equal(_ count: Int) -> [Double] {
        let count = max(count, 1)
        return Array(repeating: 1 / Double(count), count: count)
    }

    static func normalized(_ widths: [Double]) -> [Double] {
        let sum = widths.reduce(0, +)
        guard sum > 0, widths.allSatisfy({ $0 > 0 }) else { return equal(widths.count) }
        return widths.map { $0 / sum }
    }

    /// The closed pane's share goes to the others in proportion.
    static func removing(_ widths: [Double], at index: Int) -> [Double] {
        guard widths.indices.contains(index), widths.count > 1 else { return equal(max(widths.count - 1, 1)) }
        var widths = widths
        widths.remove(at: index)
        return normalized(widths)
    }

    /// Each pane's left and right edge in a reading area `total` points wide.
    static func frames(_ widths: [Double], total: Double) -> [ClosedRange<Double>] {
        var x = 0.0
        return widths.map { share in
            let start = x
            x += share * total
            return start...x
        }
    }

    /// Whether one more pane fits, at least `minWidth` wide like the others.
    static func canSplit(count: Int, total: Double) -> Bool {
        count < maxPanes && total / Double(count + 1) >= minWidth
    }

    /// Where a drop at `x` lands: a pane's right half opens a new pane after it, its left quarter one before it,
    /// and the quarter between replaces the pane's file. Without room for another pane every drop replaces.
    static func zone(at x: Double, widths: [Double], total: Double) -> DropZone {
        let frames = frames(widths, total: total)
        guard !frames.isEmpty else { return .replace(0) }
        let index = frames.firstIndex { x < $0.upperBound } ?? frames.count - 1
        guard canSplit(count: widths.count, total: total) else { return .replace(index) }
        let frame = frames[index]
        let width = frame.upperBound - frame.lowerBound
        if x < frame.lowerBound + width * leadingShare { return .insert(index) }
        if x >= frame.upperBound - width * trailingShare { return .insert(index + 1) }
        return .replace(index)
    }

    /// Dragging the divider right of pane `index` by `dx` points; both neighbors stay at least `minWidth` wide
    /// when they can, and the other panes keep their width.
    static func resize(_ widths: [Double], divider index: Int, by dx: Double, total: Double) -> [Double] {
        guard total > 0, widths.indices.contains(index + 1) else { return widths }
        var widths = widths
        let pair = widths[index] + widths[index + 1]
        let least = min(minWidth / total, pair / 2)
        let left = min(max(widths[index] + dx / total, least), pair - least)
        widths[index] = left
        widths[index + 1] = pair - left
        return widths
    }
}
