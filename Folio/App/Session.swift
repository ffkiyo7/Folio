import AppKit

/// The open windows (folder, panes with their files and reading positions, frame), saved as they change and on
/// quit, and reopened on launch when 启动时显示 is "上次的窗口".
enum Session {
    struct Entry: Equatable {
        /// The folder the window searches (ReaderModel.root), else the file's folder.
        var folder: URL?
        /// The first pane's file.
        var file: URL?
        var anchor: ReaderModel.Anchor?
        var frame: NSRect?
        /// The other panes, left to right.
        var more: [PaneEntry] = []
        /// The focused pane's index.
        var focused = 0
        /// Each pane's share of the width; empty for one pane.
        var widths: [Double] = []
    }

    struct PaneEntry: Equatable {
        var file: URL
        var anchor: ReaderModel.Anchor?
    }

    private static var saveWork: DispatchWorkItem?

    static func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { MainActor.assumeIsolated { save() } }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Front to back, then minimized windows (which are not on screen, so not in the ordered list).
    static func current() -> [Entry] {
        let ordered = NSApp.orderedWindows
        let minimized = NSApp.windows.filter { $0.isMiniaturized && !ordered.contains($0) }
        return (ordered + minimized).compactMap { window -> Entry? in
            guard let model = (window.windowController as? ReaderWindowController)?.model,
                  window.isVisible || window.isMiniaturized else { return nil }
            let first = model.panes[0]
            let more = model.panes.dropFirst().compactMap { pane in pane.fileURL.map { PaneEntry(file: $0, anchor: pane.anchor) } }
            return Entry(folder: model.root ?? model.folder?.url, file: first.fileURL, anchor: first.anchor, frame: window.frame,
                         more: more, focused: model.focusedIndex, widths: model.panes.count > 1 ? model.widths : [])
        }
    }

    static func save(_ entries: [Entry]? = nil, store: Store = .shared) {
        saveWork?.cancel()
        let entries = entries ?? current()
        store.transaction {
            store.execute("DELETE FROM session")
            for (i, e) in entries.enumerated() {
                store.execute("""
                INSERT INTO session (position, folder, file, line, delta, frame, panes, focused, widths)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, [
                    .int(i),
                    e.folder.map { .text($0.path) } ?? .null,
                    e.file.map { .text($0.path) } ?? .null,
                    e.anchor.map { .int($0.line) } ?? .null,
                    e.anchor.map { .double($0.delta) } ?? .null,
                    e.frame.map { .text(NSStringFromRect($0)) } ?? .null,
                    e.more.isEmpty ? .null : .text(encode(e.more)),
                    .int(e.focused),
                    e.widths.isEmpty ? .null : .text(e.widths.map { String($0) }.joined(separator: ","))
                ])
            }
        }
    }

    static func load(store: Store = .shared) -> [Entry] {
        store.query("SELECT folder, file, line, delta, frame, panes, focused, widths FROM session ORDER BY position").map { row in
            Entry(
                folder: row[0].text.map { URL(fileURLWithPath: $0, isDirectory: true) },
                file: row[1].text.map { URL(fileURLWithPath: $0) },
                anchor: row[2].int.map { ReaderModel.Anchor(line: $0, delta: row[3].double ?? 0) },
                frame: row[4].text.map { NSRectFromString($0) },
                more: row[5].text.map(decode) ?? [],
                focused: row[6].int ?? 0,
                widths: row[7].text.map { $0.split(separator: ",").compactMap { Double($0) } } ?? []
            )
        }
    }

    /// The other panes as JSON: [{"file", "line", "delta"}].
    private static func encode(_ panes: [PaneEntry]) -> String {
        let list: [[String: Any]] = panes.map { pane in
            var item: [String: Any] = ["file": pane.file.path]
            if let anchor = pane.anchor {
                item["line"] = anchor.line
                item["delta"] = anchor.delta
            }
            return item
        }
        guard let data = try? JSONSerialization.data(withJSONObject: list) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func decode(_ json: String) -> [PaneEntry] {
        guard let list = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let path = item["file"] as? String else { return nil }
            let anchor = (item["line"] as? Int).map { ReaderModel.Anchor(line: $0, delta: item["delta"] as? Double ?? 0) }
            return PaneEntry(file: URL(fileURLWithPath: path), anchor: anchor)
        }
    }

    /// Reopens the saved windows, back to front so the front one ends up on top, with their panes. Files that are
    /// gone fall back to the window's folder (and gone panes are left out); folders that are gone are skipped.
    /// Returns whether anything opened.
    @discardableResult
    static func restore(store: Store = .shared) -> Bool {
        var opened = false
        for entry in load(store: store).reversed() {
            let fm = FileManager.default
            let target: URL
            if let file = entry.file, fm.fileExists(atPath: file.path) {
                target = file
            } else if let folder = entry.folder ?? entry.file?.deletingLastPathComponent(), folder.isDirectory {
                target = folder
            } else {
                continue
            }
            let isFile = target == entry.file
            let model = WindowManager.shared.openInNewWindow(target, frame: entry.frame, anchor: isFile ? entry.anchor : nil,
                                                             root: isFile ? entry.folder : nil)
            if isFile && !entry.more.isEmpty {
                model.restorePanes(entry.more.map { ($0.file, $0.anchor) }, focused: entry.focused, widths: entry.widths)
            }
            opened = true
        }
        return opened
    }
}
