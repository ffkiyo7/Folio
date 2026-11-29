import Foundation

/// Unsaved buffers kept on disk while they are unsaved (docs/editing-spec.md §2.1): every few seconds a buffer with
/// changes is written to `Application Support/Folio/drafts/`, one file per document path, and removed once the
/// buffer is saved or its changes are dropped. A draft left behind after a crash is offered back the next time the
/// file is edited.
struct Drafts {
    nonisolated struct Draft: Codable, Equatable, Sendable {
        var path: String
        var text: String
        /// The hash of the version on disk the buffer started from.
        var baseHash: String
        /// That version's text, so the draft can be merged with what is on disk when it is restored. Nil in drafts
        /// written before it was kept.
        var base: String?
        var saved: Date
    }

    static let shared = Drafts(folder: DataFolder.url.appendingPathComponent("drafts", isDirectory: true))

    let folder: URL

    func save(_ draft: Draft) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(draft) else { return }
        try? data.write(to: file(for: draft.path), options: .atomic)
    }

    func load(_ path: String) -> Draft? {
        guard let data = try? Data(contentsOf: file(for: path)) else { return nil }
        return try? JSONDecoder().decode(Draft.self, from: data)
    }

    func remove(_ path: String) {
        try? FileManager.default.removeItem(at: file(for: path))
    }

    /// Keeps a version that is about to be replaced (用磁盘版本), under its own name so it doesn't take the slot
    /// of the buffer's draft.
    func keep(_ text: String, for path: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let name = (path as NSString).lastPathComponent
        try? Data(text.utf8).write(to: folder.appendingPathComponent("\(name).\(stamp).kept"), options: .atomic)
    }

    private func file(for path: String) -> URL {
        folder.appendingPathComponent(String(textHash(path).prefix(24)) + ".json")
    }
}
