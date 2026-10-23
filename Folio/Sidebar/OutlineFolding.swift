import Foundation

/// Folding headings in the sidebar's outline: a folded heading hides the deeper ones after it, up to the next heading
/// at its level or above. Kept free of views so it can be unit tested.
enum OutlineFolding {
    /// Headings with deeper ones under them, which can fold.
    static func parents(_ items: [OutlineItem]) -> Set<String> {
        var parents: Set<String> = []
        for (item, next) in zip(items, items.dropFirst()) where next.level > item.level {
            parents.insert(item.id)
        }
        return parents
    }

    /// The headings left once the folded ones hide what is under them.
    static func visible(_ items: [OutlineItem], folded: Set<String>) -> [OutlineItem] {
        var shown: [OutlineItem] = []
        var hiddenBelow: Int?
        for item in items {
            if let level = hiddenBelow, item.level > level { continue }
            hiddenBelow = folded.contains(item.id) ? item.level : nil
            shown.append(item)
        }
        return shown
    }

    /// The visible heading that stands for `id`: itself, or the folded one it is under.
    static func shown(for id: String?, in items: [OutlineItem], folded: Set<String>) -> String? {
        guard let id else { return nil }
        var folder: OutlineItem?
        for item in items {
            if let open = folder, item.level <= open.level { folder = nil }
            if item.id == id { return folder?.id ?? id }
            if folder == nil, folded.contains(item.id) { folder = item }
        }
        return id
    }
}
