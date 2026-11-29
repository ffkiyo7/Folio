import CryptoKit
import Foundation

/// Folio's own history for files git doesn't track: a snapshot each time Folio sees an open file's text, stored
/// by content hash next to Folio's other data (never in the file's folder). Kept per file: the newest 50, none
/// older than 30 days (the newest one always stays); 500 MB in all, oldest first beyond that.
final class LocalSnapshots {
    nonisolated struct Record: Equatable, Sendable {
        var path: String
        var hash: String
        var taken: Date
        var size: Int
        /// Lines added and removed since the snapshot before it.
        var added: Int
        var removed: Int
        /// Forced baseline snapshot (e.g. before handing comments to an agent): protected from 60 s coalescing.
        var pinned = false
    }

    static let shared = LocalSnapshots(store: .shared, folder: DataFolder.url.appendingPathComponent("Snapshots", isDirectory: true))

    nonisolated static let perFile = 50
    nonisolated static let maxAge: TimeInterval = 30 * 24 * 3600
    nonisolated static let maxBytes = 500 * 1024 * 1024
    /// Larger files aren't snapshotted.
    nonisolated static let maxFileSize = 2 * 1024 * 1024
    /// A change this soon after the last one replaces it, so an agent writing every few seconds doesn't push
    /// everything older out.
    nonisolated static let coalesce: TimeInterval = 60

    private let store: Store
    private let folder: URL
    /// Files git tracks have their history there; looked up once per file.
    private var tracked: [String: Bool] = [:]

    init(store: Store, folder: URL) {
        self.store = store
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private var queue: Task<Void, Never>?

    /// Notes the text Folio just read, after any earlier notes. Does nothing for files in git and very large files,
    /// unless `force` (保留我的, 拷贝评论指令): kept whatever git has, and never coalesced. `pin` marks it as the
    /// review baseline (拷贝评论指令 only): the newest pinned one of a file outlives the limits.
    func note(_ url: URL, text: String, force: Bool = false, pin: Bool = false, taken: Date? = nil) {
        let previous = queue
        queue = Task {
            await previous?.value
            await record(url, text: text, now: taken ?? .now, force: force, pin: pin)
        }
    }

    /// Waits for the notes so far (tests).
    func settle() async {
        await queue?.value
    }

    func record(_ url: URL, text: String, now: Date = .now, force: Bool = false, pin: Bool = false) async {
        let force = force || pin
        let path = url.standardizedFileURL.path
        guard text.utf8.count <= Self.maxFileSize else { return }
        let known = tracked[path]
        let recent = Array(list(path).prefix(2))
        let folder = folder
        let latestText = recent.first.flatMap { content(hash: $0.hash) }
        // Forced baselines never overwrite a recent snapshot, and normal snapshots never overwrite a pinned baseline.
        let merge = !force && recent.count >= 2 && !recent[0].pinned && now.timeIntervalSince(recent[0].taken) < Self.coalesce
        let baseText = merge ? content(hash: recent[1].hash) : latestText
        let result = await Task.detached(priority: .utility) { () -> (tracked: Bool, duplicateOfLatest: Bool, record: Record?) in
            let isTracked = known ?? (GitHistory.commits(for: url, limit: 1) != nil)
            guard !isTracked || force else { return (true, false, nil) }
            let hash = Self.hash(text)
            if hash == recent.first?.hash { return (false, true, nil) }
            let file = folder.appendingPathComponent(hash)
            if !FileManager.default.fileExists(atPath: file.path) { try? Data(text.utf8).write(to: file, options: .atomic) }
            var added = 0, removed = 0
            if let baseText {
                (added, removed) = LineDiff.counts(LineDiff.ops(LineDiff.lines(baseText), LineDiff.lines(text)))
            }
            return (false, false, Record(path: path, hash: hash, taken: now, size: text.utf8.count, added: added, removed: removed, pinned: pin))
        }.value
        if !force { tracked[path] = result.tracked }
        if result.duplicateOfLatest {
            if pin, let last = recent.first, !last.pinned {
                store.execute("UPDATE snapshots SET pinned = 1 WHERE path = ? AND hash = ? AND taken = ?",
                              [.text(path), .text(last.hash), .double(last.taken.timeIntervalSince1970)])
            }
            return
        }
        guard let record = result.record else { return }
        store.transaction {
            if merge, let last = recent.first {
                store.execute("DELETE FROM snapshots WHERE path = ? AND hash = ? AND taken = ?",
                              [.text(path), .text(last.hash), .double(last.taken.timeIntervalSince1970)])
            }
            store.execute("INSERT INTO snapshots (path, hash, taken, size, added, removed, pinned) VALUES (?, ?, ?, ?, ?, ?, ?)", [
                .text(record.path), .text(record.hash), .double(record.taken.timeIntervalSince1970),
                .int(record.size), .int(record.added), .int(record.removed), .int(record.pinned ? 1 : 0)
            ])
        }
        prune(now: now)
    }

    /// A file's snapshots, newest first.
    func list(_ path: String) -> [Record] {
        store.query("SELECT path, hash, taken, size, added, removed, pinned FROM snapshots WHERE path = ? ORDER BY taken DESC",
                    [.text(path)]).map(Self.record)
    }

    func content(hash: String) -> String? {
        try? String(contentsOf: folder.appendingPathComponent(hash), encoding: .utf8)
    }

    /// Applies the limits and removes stored texts no snapshot refers to any more.
    func prune(now: Date = .now) {
        let all = store.query("SELECT path, hash, taken, size, added, removed, pinned FROM snapshots").map(Self.record)
        let expired = Self.expired(all, now: now)
        guard !expired.isEmpty else { return }
        store.transaction {
            for r in expired {
                store.execute("DELETE FROM snapshots WHERE path = ? AND hash = ? AND taken = ?",
                              [.text(r.path), .text(r.hash), .double(r.taken.timeIntervalSince1970)])
            }
        }
        let kept = Set(store.query("SELECT DISTINCT hash FROM snapshots").compactMap { $0.first?.text })
        for r in expired where !kept.contains(r.hash) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(r.hash))
        }
    }

    /// Which snapshots the limits drop: per file beyond the newest `perFile` or older than `maxAge` (the newest
    /// always stays, and so does the newest pinned one: the review baseline), then the oldest anywhere while the
    /// total is over `maxBytes`.
    nonisolated static func expired(_ records: [Record], now: Date, perFile: Int = perFile, maxAge: TimeInterval = maxAge,
                                     maxBytes: Int = maxBytes) -> [Record] {
        var expired: [Record] = []
        var kept: [Record] = []
        var newest: Set<Int> = []
        for (_, group) in Dictionary(grouping: records, by: \.path) {
            let sorted = group.sorted { $0.taken > $1.taken }
            let baseline = sorted.firstIndex(where: \.pinned)
            for (i, r) in sorted.enumerated() {
                if i == 0 || i == baseline {
                    kept.append(r)
                    newest.insert(kept.count - 1)
                } else if i >= perFile || now.timeIntervalSince(r.taken) > maxAge {
                    expired.append(r)
                } else {
                    kept.append(r)
                }
            }
        }
        var total = kept.reduce(0) { $0 + $1.size }
        guard total > maxBytes else { return expired }
        let oldestFirst = kept.indices.filter { !newest.contains($0) }.sorted { kept[$0].taken < kept[$1].taken }
        for i in oldestFirst where total > maxBytes {
            expired.append(kept[i])
            total -= kept[i].size
        }
        return expired
    }

    nonisolated static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func record(_ row: [Store.Value]) -> Record {
        Record(path: row[0].text ?? "", hash: row[1].text ?? "", taken: Date(timeIntervalSince1970: row[2].double ?? 0),
               size: row[3].int ?? 0, added: row[4].int ?? 0, removed: row[5].int ?? 0,
               pinned: row.count > 6 ? (row[6].int ?? 0) != 0 : false)
    }
}
