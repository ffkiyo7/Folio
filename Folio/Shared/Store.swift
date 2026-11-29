import AppKit
import Observation
import SQLite3

/// Folio's own data folder, `~/Library/Application Support/Folio/`. Tests get a throwaway one.
enum DataFolder {
    static let url: URL = {
        let url: URL
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            url = FileManager.default.temporaryDirectory.appendingPathComponent("FolioTestData-\(UUID().uuidString)", isDirectory: true)
        } else {
            url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Folio", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
}

/// A small wrapper over the system SQLite: session state, recents, annotations and the snapshot list live in one file.
final class Store {
    static let shared = Store(url: DataFolder.url.appendingPathComponent("folio.sqlite"))

    enum Value: Equatable {
        case int(Int)
        case double(Double)
        case text(String)
        case null

        var int: Int? { if case .int(let v) = self { v } else { nil } }
        var double: Double? {
            switch self {
            case .double(let v): v
            case .int(let v): Double(v)
            default: nil
            }
        }
        var text: String? { if case .text(let v) = self { v } else { nil } }
    }

    private var db: OpaquePointer?
    /// Statements that failed so far; a transaction rolls back when this grows inside it.
    private var failures = 0

    init(url: URL) {
        if sqlite3_open(url.path, &db) != SQLITE_OK {
            #if DEBUG
            print("Folio SQLite: cannot open", url.path, db.map { String(cString: sqlite3_errmsg($0)) } ?? "")
            #endif
            sqlite3_close(db)
            db = nil
            return
        }
        execute("PRAGMA journal_mode = WAL")
        migrate()
    }

    isolated deinit { sqlite3_close(db) }

    private func migrate() {
        let version = query("PRAGMA user_version").first?.first?.int ?? 0
        if version < 1 {
            execute("""
            CREATE TABLE IF NOT EXISTS recent_files (path TEXT PRIMARY KEY, opened REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS recent_folders (path TEXT PRIMARY KEY, last_file TEXT, opened REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS session (
                position INTEGER NOT NULL, folder TEXT, file TEXT, line INTEGER, delta REAL, frame TEXT
            );
            PRAGMA user_version = 1;
            """)
        }
        if version < 2 {
            // Split view (the session's other panes), annotations and local snapshots for the timeline.
            transaction {
                execute("ALTER TABLE session ADD COLUMN panes TEXT")
                execute("ALTER TABLE session ADD COLUMN focused INTEGER")
                execute("ALTER TABLE session ADD COLUMN widths TEXT")
                execute("""
                CREATE TABLE IF NOT EXISTS annotations (
                    id TEXT PRIMARY KEY, path TEXT NOT NULL, quote TEXT NOT NULL, prefix TEXT NOT NULL,
                    suffix TEXT NOT NULL, line INTEGER NOT NULL, color TEXT NOT NULL, note TEXT NOT NULL,
                    created REAL NOT NULL
                )
                """)
                execute("CREATE INDEX IF NOT EXISTS annotations_path ON annotations (path)")
                execute("""
                CREATE TABLE IF NOT EXISTS snapshots (
                    path TEXT NOT NULL, hash TEXT NOT NULL, taken REAL NOT NULL, size INTEGER NOT NULL,
                    added INTEGER NOT NULL, removed INTEGER NOT NULL
                )
                """)
                execute("CREATE INDEX IF NOT EXISTS snapshots_path ON snapshots (path, taken)")
                execute("PRAGMA user_version = 2")
            }
        }
        if version < 3 {
            // Comments: threads taken out of their files once handled, and how much of each thread has been read.
            transaction {
                execute("""
                CREATE TABLE IF NOT EXISTS comment_archive (
                    path TEXT NOT NULL, id TEXT NOT NULL, block TEXT NOT NULL, quote TEXT, line INTEGER NOT NULL,
                    archived REAL NOT NULL, PRIMARY KEY (path, id)
                )
                """)
                execute("""
                CREATE TABLE IF NOT EXISTS comment_reads (
                    path TEXT NOT NULL, id TEXT NOT NULL, seen INTEGER NOT NULL, PRIMARY KEY (path, id)
                )
                """)
                execute("PRAGMA user_version = 3")
            }
        }
        if version < 4 {
            // Review mode: forced baseline snapshots are pinned so the 60 s coalesce rule never overwrites them.
            transaction {
                execute("ALTER TABLE snapshots ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0")
                execute("PRAGMA user_version = 4")
            }
        }
    }

    // MARK: Statements

    @discardableResult
    func execute(_ sql: String, _ args: [Value] = []) -> Bool {
        guard let db else { return false }
        if args.isEmpty {
            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { return failed(sql) }
            return true
        }
        guard let stmt = prepare(sql, args) else { return false }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_DONE else { return failed(sql) }
        return true
    }

    func query(_ sql: String, _ args: [Value] = []) -> [[Value]] {
        guard let stmt = prepare(sql, args) else { return [] }
        defer { sqlite3_finalize(stmt) }
        var rows: [[Value]] = []
        var step = sqlite3_step(stmt)
        defer { if step != SQLITE_DONE { failed(sql) } }
        while step == SQLITE_ROW {
            var row: [Value] = []
            for i in 0..<sqlite3_column_count(stmt) {
                switch sqlite3_column_type(stmt, i) {
                case SQLITE_INTEGER: row.append(.int(Int(sqlite3_column_int64(stmt, i))))
                case SQLITE_FLOAT: row.append(.double(sqlite3_column_double(stmt, i)))
                case SQLITE_TEXT: row.append(.text(String(cString: sqlite3_column_text(stmt, i))))
                default: row.append(.null)
                }
            }
            rows.append(row)
            step = sqlite3_step(stmt)
        }
        return rows
    }

    /// Runs `body` in one transaction, rolled back when a statement in it fails. Returns whether it was committed.
    @discardableResult
    func transaction(_ body: () -> Void) -> Bool {
        guard execute("BEGIN") else { return false }
        let before = failures
        body()
        if failures == before && execute("COMMIT") { return true }
        execute("ROLLBACK")
        return false
    }

    /// Counts the failure and, in debug builds, says what went wrong. Returns false, for `execute`.
    @discardableResult
    private func failed(_ sql: String) -> Bool {
        failures += 1
        #if DEBUG
        print("Folio SQLite error:", db.map { String(cString: sqlite3_errmsg($0)) } ?? "not open", "—", sql)
        #endif
        return false
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func prepare(_ sql: String, _ args: [Value]) -> OpaquePointer? {
        guard let db else { return nil }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            sqlite3_finalize(stmt)
            failed(sql)
            return nil
        }
        for (i, arg) in args.enumerated() {
            let index = Int32(i + 1)
            switch arg {
            case .int(let v): sqlite3_bind_int64(stmt, index, Int64(v))
            case .double(let v): sqlite3_bind_double(stmt, index, v)
            case .text(let v): sqlite3_bind_text(stmt, index, v, -1, Self.transient)
            case .null: sqlite3_bind_null(stmt, index)
            }
        }
        return stmt
    }
}

/// Recently opened files (welcome window) and folders with the file last read in each (global shortcut panel).
enum Recents {
    struct File: Identifiable, Equatable {
        let url: URL
        let opened: Date
        var id: URL { url }
    }

    struct Folder: Identifiable, Equatable {
        let url: URL
        let lastFile: URL?
        let opened: Date
        var id: URL { url }
    }

    private static let keep = 50

    static func noteOpened(file url: URL, store: Store = .shared) {
        let now = Date().timeIntervalSince1970
        let folder = url.deletingLastPathComponent().standardizedFileURL
        store.transaction {
            store.execute("INSERT OR REPLACE INTO recent_files (path, opened) VALUES (?, ?)", [.text(url.path), .double(now)])
            store.execute("INSERT OR REPLACE INTO recent_folders (path, last_file, opened) VALUES (?, ?, ?)",
                          [.text(folder.path), .text(url.path), .double(now)])
            prune(store)
        }
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        RecentsMenu.shared.changed()
    }

    /// A folder window with nothing to open still counts as a visit to the folder.
    static func noteOpened(folder url: URL, store: Store = .shared) {
        let now = Date().timeIntervalSince1970
        store.execute("""
        INSERT INTO recent_folders (path, last_file, opened) VALUES (?, NULL, ?)
        ON CONFLICT(path) DO UPDATE SET opened = excluded.opened
        """, [.text(url.standardizedFileURL.path), .double(now)])
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    /// Newest first; files that no longer exist are left out.
    static func files(limit: Int = 20, store: Store = .shared) -> [File] {
        store.query("SELECT path, opened FROM recent_files ORDER BY opened DESC LIMIT ?", [.int(limit * 2)])
            .compactMap { row -> File? in
                guard let path = row[0].text, FileManager.default.fileExists(atPath: path) else { return nil }
                return File(url: URL(fileURLWithPath: path), opened: Date(timeIntervalSince1970: row[1].double ?? 0))
            }
            .prefix(limit)
            .map { $0 }
    }

    static func folders(limit: Int = 20, store: Store = .shared) -> [Folder] {
        store.query("SELECT path, last_file, opened FROM recent_folders ORDER BY opened DESC LIMIT ?", [.int(limit * 2)])
            .compactMap { row -> Folder? in
                guard let path = row[0].text else { return nil }
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return nil }
                let last = row[1].text.flatMap { FileManager.default.fileExists(atPath: $0) ? URL(fileURLWithPath: $0) : nil }
                return Folder(url: URL(fileURLWithPath: path, isDirectory: true), lastFile: last,
                              opened: Date(timeIntervalSince1970: row[2].double ?? 0))
            }
            .prefix(limit)
            .map { $0 }
    }

    static func clear(store: Store = .shared) {
        store.execute("DELETE FROM recent_files")
        store.execute("DELETE FROM recent_folders")
    }

    private static func prune(_ store: Store) {
        store.execute("DELETE FROM recent_files WHERE path NOT IN (SELECT path FROM recent_files ORDER BY opened DESC LIMIT ?)", [.int(keep * 4)])
        store.execute("DELETE FROM recent_folders WHERE path NOT IN (SELECT path FROM recent_folders ORDER BY opened DESC LIMIT ?)", [.int(keep)])
    }
}

/// 文件 › 打开最近使用的文件 (docs/editing-spec.md §6.2): the menu reads this, so it follows Recents.
@Observable
final class RecentsMenu {
    static let shared = RecentsMenu()
    private var version = 0

    var files: [Recents.File] {
        _ = version
        return Recents.files(limit: 15)
    }

    func changed() { version += 1 }

    func clear() {
        Recents.clear()
        NSDocumentController.shared.clearRecentDocuments(nil)
        changed()
    }

    /// The file's name, with the worktree it is in so it isn't mistaken for the main checkout's copy.
    static func label(_ url: URL) -> String {
        guard let worktree = Worktree.of(url) else { return url.lastPathComponent }
        return url.lastPathComponent + " — " + worktree.name
    }
}
