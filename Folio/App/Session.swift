import AppKit

/// The open windows (folder, file, reading position, frame), saved as they change and on quit,
/// and reopened on launch when "启动时恢复上次的窗口" is on.
enum Session {
    struct Entry: Equatable {
        var folder: URL?
        var file: URL?
        var anchor: ReaderModel.Anchor?
        var frame: NSRect?
    }

    private static var saveWork: DispatchWorkItem?

    static func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { MainActor.assumeIsolated { save() } }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Front to back.
    static func current() -> [Entry] {
        NSApp.orderedWindows.compactMap { window -> Entry? in
            guard let model = (window.windowController as? ReaderWindowController)?.model, window.isVisible else { return nil }
            return Entry(folder: model.folder?.url, file: model.fileURL, anchor: model.anchor, frame: window.frame)
        }
    }

    static func save(_ entries: [Entry]? = nil, store: Store = .shared) {
        saveWork?.cancel()
        let entries = entries ?? current()
        store.transaction {
            store.execute("DELETE FROM session")
            for (i, e) in entries.enumerated() {
                store.execute("INSERT INTO session (position, folder, file, line, delta, frame) VALUES (?, ?, ?, ?, ?, ?)", [
                    .int(i),
                    e.folder.map { .text($0.path) } ?? .null,
                    e.file.map { .text($0.path) } ?? .null,
                    e.anchor.map { .int($0.line) } ?? .null,
                    e.anchor.map { .double($0.delta) } ?? .null,
                    e.frame.map { .text(NSStringFromRect($0)) } ?? .null
                ])
            }
        }
    }

    static func load(store: Store = .shared) -> [Entry] {
        store.query("SELECT folder, file, line, delta, frame FROM session ORDER BY position").map { row in
            Entry(
                folder: row[0].text.map { URL(fileURLWithPath: $0, isDirectory: true) },
                file: row[1].text.map { URL(fileURLWithPath: $0) },
                anchor: row[2].int.map { ReaderModel.Anchor(line: $0, delta: row[3].double ?? 0) },
                frame: row[4].text.map { NSRectFromString($0) }
            )
        }
    }

    /// Reopens the saved windows, back to front so the front one ends up on top. Files that are gone
    /// fall back to their folder; folders that are gone are skipped. Returns whether anything opened.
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
            WindowManager.shared.openInNewWindow(target, frame: entry.frame,
                                                 anchor: target == entry.file ? entry.anchor : nil)
            opened = true
        }
        return opened
    }
}
