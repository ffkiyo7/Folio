import Foundation

/// What Folio keeps about comments outside the files (Store v3): threads handled with ✓, taken out of their file
/// and kept here for 重新打开, and how many messages of each thread have been read (the unread dot).
enum CommentStore {
    struct Archived: Identifiable, Equatable {
        var id: String
        var path: String
        /// The block as it was in the file, without its indentation.
        var block: String
        var quote: String?
        var line: Int
        var archived: Date

        var thread: KaniThread? { KaniFormat.parse(block).threads.first }
    }

    static func archive(_ t: KaniThread, path: String, store: Store = .shared) {
        archiveAll([t], path: path, store: store)
    }

    /// Archives multiple threads in a single SQLite transaction (全部确认).
    static func archiveAll(_ threads: [KaniThread], path: String, store: Store = .shared) {
        guard !threads.isEmpty else { return }
        let now = Date.now.timeIntervalSince1970
        store.transaction {
            for t in threads {
                var plain = t
                plain.indent = ""
                store.execute("""
                INSERT OR REPLACE INTO comment_archive (path, id, block, quote, line, archived) VALUES (?, ?, ?, ?, ?, ?)
                """, [.text(path), .text(t.id), .text(KaniFormat.block(plain).joined(separator: "\n")),
                      t.quote.map { .text($0) } ?? .null, .int(t.lines.lowerBound), .double(now)])
            }
        }
    }

    static func archived(_ path: String, store: Store = .shared) -> [Archived] {
        store.query("SELECT id, block, quote, line, archived FROM comment_archive WHERE path = ? ORDER BY archived DESC",
                    [.text(path)]).map { row in
            Archived(id: row[0].text ?? "", path: path, block: row[1].text ?? "", quote: row[2].text, line: row[3].int ?? 0,
                     archived: Date(timeIntervalSince1970: row[4].double ?? 0))
        }
    }

    static func unarchive(_ id: String, path: String, store: Store = .shared) {
        store.execute("DELETE FROM comment_archive WHERE path = ? AND id = ?", [.text(path), .text(id)])
    }

    static func seen(_ path: String, store: Store = .shared) -> [String: Int] {
        var seen: [String: Int] = [:]
        for row in store.query("SELECT id, seen FROM comment_reads WHERE path = ?", [.text(path)]) {
            if let id = row[0].text { seen[id] = row[1].int ?? 0 }
        }
        return seen
    }

    static func markSeen(_ id: String, count: Int, path: String, store: Store = .shared) {
        store.execute("INSERT OR REPLACE INTO comment_reads (path, id, seen) VALUES (?, ?, ?)", [.text(path), .text(id), .int(count)])
    }
}
