import CoreServices
import CryptoKit
import Darwin
import Foundation

/// Sidecar storage and live watcher for Agent "working" status (docs/review-mode-spec.md §3).
/// State lives solely under `~/Library/Caches/Folio/activity/<path-sha256>/<agent>-<threadId|doc>.json`
/// and never touches the Markdown document.
nonisolated enum CommentActivityStore {
    struct Entry: Codable, Equatable, Sendable {
        var file: String
        var agent: String
        var threadId: String?
        var action: String
        var pid: Int32?
        var startedAt: Double

        enum CodingKeys: String, CodingKey {
            case file, agent, threadId, action, pid, startedAt
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(file, forKey: .file)
            try c.encode(agent, forKey: .agent)
            try c.encode(threadId, forKey: .threadId)
            try c.encode(action, forKey: .action)
            try c.encode(pid, forKey: .pid)
            try c.encode(startedAt, forKey: .startedAt)
        }
    }

    /// 10-minute expiration fallback when an agent stops without calling `stop` or writing the file.
    static let timeout: TimeInterval = 600

    /// Tests get a throwaway one, like DataFolder: they never write into the real cache.
    static let defaultRoot: URL = {
        let environment = ProcessInfo.processInfo.environment
        if let override = environment["FOLIO_ACTIVITY_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        if environment["XCTestConfigurationFilePath"] != nil {
            return FileManager.default.temporaryDirectory.appendingPathComponent("FolioTestActivity-\(UUID().uuidString)", isDirectory: true)
        }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Folio", isDirectory: true)
            .appendingPathComponent("activity", isDirectory: true)
    }()

    /// Resolves symlinks so `/tmp/...` and `/private/tmp/...` produce the exact same hash.
    static func canonicalPath(for url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    static func pathHash(for canonicalPath: String) -> String {
        SHA256.hash(data: Data(canonicalPath.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func directory(for url: URL, root: URL = defaultRoot) -> URL {
        root.appendingPathComponent(pathHash(for: canonicalPath(for: url)), isDirectory: true)
    }

    /// Safe filename slug for an agent name: lowercase `[a-z0-9-_]`. A name that loses characters to that
    /// ("小明", "小红") gets a short hash of itself, so two names never share a file.
    static func slug(_ agent: String) -> String {
        let lower = agent.lowercased()
        let s = lower.filter { ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9") || $0 == "-" || $0 == "_" }
        if !s.isEmpty && s == lower { return s }
        let hash = SHA256.hash(data: Data(lower.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
        return (s.isEmpty ? "agent" : s) + "-" + hash
    }

    /// Short-form ids (`~N`) drift when lines change and always map to document-level (`nil`).
    static func normalizedThreadID(_ raw: String?) -> String? {
        guard var id = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        if id.hasPrefix("#") { id = String(id.dropFirst()) }
        if id.isEmpty || id.hasPrefix("~") { return nil }
        let safe = id.lowercased().filter { ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9") }
        return safe.isEmpty ? nil : safe
    }

    private static func filename(agent: String, threadId: String?) -> String {
        "\(slug(agent))-\(threadId ?? "doc").json"
    }

    /// Writes or renews a single sidecar entry file atomically.
    @discardableResult
    static func start(file url: URL, agent: String, threadId: String?, pid: Int32? = nil,
                      now: Date = .now, root: URL = defaultRoot) -> Entry? {
        let canonical = canonicalPath(for: url)
        let dir = root.appendingPathComponent(pathHash(for: canonical), isDirectory: true)
        let normalizedID = normalizedThreadID(threadId)
        let entry = Entry(file: canonical, agent: agent, threadId: normalizedID, action: "working",
                          pid: pid, startedAt: now.timeIntervalSince1970)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(entry) else { return nil }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let target = dir.appendingPathComponent(filename(agent: agent, threadId: normalizedID))
            try data.write(to: target, options: .atomic)
            return entry
        } catch {
            return nil
        }
    }

    /// Stops working status: when `threadId` is given, removes that single entry (`~N` maps to `doc`);
    /// when omitted, removes all entries for `agent` on `file` (doc-level + all thread-level).
    static func stop(file url: URL, agent: String, threadId: String?, root: URL = defaultRoot) {
        let dir = directory(for: url, root: root)
        let fm = FileManager.default
        if let raw = threadId, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let normalizedID = normalizedThreadID(raw)
            let target = dir.appendingPathComponent(filename(agent: agent, threadId: normalizedID))
            try? fm.removeItem(at: target)
        } else {
            // By the name inside each entry: a file-name prefix would also take "claude-code-…" for "claude".
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
            let decoder = JSONDecoder()
            for item in items where item.pathExtension == "json" {
                guard let data = try? Data(contentsOf: item), let entry = try? decoder.decode(Entry.self, from: data),
                      slug(entry.agent) == slug(agent) else { continue }
                try? fm.removeItem(at: item)
            }
        }
        cleanupEmptyDirectory(dir)
    }

    /// Removes thread-level working entries for `threadId` (never touches doc-level `*-doc.json`).
    static func clearThread(file url: URL, threadId: String, root: URL = defaultRoot) {
        guard let id = normalizedThreadID(threadId) else { return }
        let dir = directory(for: url, root: root)
        let fm = FileManager.default
        let suffix = "-\(id).json"
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for item in items where item.lastPathComponent.hasSuffix(suffix) {
            try? fm.removeItem(at: item)
        }
        cleanupEmptyDirectory(dir)
    }

    /// Removes all document-level (`*-doc.json`) working entries for `file`.
    static func clearDoc(file url: URL, root: URL = defaultRoot) {
        let dir = directory(for: url, root: root)
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for item in items where item.lastPathComponent.hasSuffix("-doc.json") {
            try? fm.removeItem(at: item)
        }
        cleanupEmptyDirectory(dir)
    }

    /// Reads active entries for `file`, pruning expired (> timeout) and dead-PID (only when `pid != nil`) files.
    static func load(file url: URL, now: Date = .now, timeout: TimeInterval = timeout,
                     root: URL = defaultRoot) -> [Entry] {
        let dir = directory(for: url, root: root)
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [] }
        let decoder = JSONDecoder()
        let cutoff = now.timeIntervalSince1970 - timeout
        var active: [Entry] = []
        var removedAny = false
        for item in items where item.pathExtension == "json" {
            guard let data = try? Data(contentsOf: item),
                  let entry = try? decoder.decode(Entry.self, from: data) else {
                continue
            }
            if entry.startedAt < cutoff {
                try? fm.removeItem(at: item)
                removedAny = true
                continue
            }
            if let pid = entry.pid, !isProcessAlive(pid) {
                try? fm.removeItem(at: item)
                removedAny = true
                continue
            }
            active.append(entry)
        }
        if removedAny { cleanupEmptyDirectory(dir) }
        return active.sorted {
            if $0.startedAt != $1.startedAt { return $0.startedAt < $1.startedAt }
            return $0.agent < $1.agent
        }
    }

    static func isProcessAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    /// rmdir only removes a directory that is empty at that moment: an entry another agent's `start` just wrote
    /// stays (ENOTEMPTY).
    private static func cleanupEmptyDirectory(_ dir: URL) {
        _ = Darwin.rmdir(dir.path)
    }
}

/// Watches the activity sidecar directory via FSEvents while any Markdown document is open,
/// plus a 3-second liveness/expiry timer only while active entries exist.
@MainActor
final class CommentActivity {
    static let shared = CommentActivity(root: CommentActivityStore.defaultRoot)

    let root: URL
    private struct Subscription {
        let url: URL
        let hash: String
        let callback: ([CommentActivityStore.Entry]) -> Void
    }

    private var subscriptions: [UUID: Subscription] = [:]
    private var stream: FSEventStreamRef?
    private var timer: Timer?
    private var hasActiveEntries = false

    init(root: URL) {
        self.root = root
    }

    isolated deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        timer?.invalidate()
    }

    @discardableResult
    func subscribe(url: URL, onChange: @escaping ([CommentActivityStore.Entry]) -> Void) -> UUID {
        let token = UUID()
        let canonical = CommentActivityStore.canonicalPath(for: url)
        let hash = CommentActivityStore.pathHash(for: canonical)
        subscriptions[token] = Subscription(url: url, hash: hash, callback: onChange)
        ensureStream()
        let entries = CommentActivityStore.load(file: url, root: root)
        onChange(entries)
        updateTimer()
        return token
    }

    func unsubscribe(_ token: UUID) {
        subscriptions.removeValue(forKey: token)
        if subscriptions.isEmpty {
            stopStream()
            stopTimer()
        } else {
            updateTimer()
        }
    }

    /// Forces an immediate reload for all subscribers (useful after local clears or in tests).
    func refreshAll(now: Date = .now) {
        var anyActive = false
        for sub in subscriptions.values {
            let entries = CommentActivityStore.load(file: sub.url, now: now, root: root)
            if !entries.isEmpty { anyActive = true }
            sub.callback(entries)
        }
        hasActiveEntries = anyActive
        updateTimer()
    }

    private func ensureStream() {
        guard stream == nil else { return }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        let paths = [root.path] as CFArray
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            commentActivityFSEventsCallback,
            &context,
            paths,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.15,
            flags
        ) else { return }
        FSEventStreamSetDispatchQueue(created, DispatchQueue.main)
        FSEventStreamStart(created)
        stream = created
    }

    private func stopStream() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func updateTimer() {
        let shouldRun = !subscriptions.isEmpty && (hasActiveEntries || subscriptions.values.contains { !CommentActivityStore.load(file: $0.url, root: root).isEmpty })
        if shouldRun {
            guard timer == nil else { return }
            timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshAll()
                }
            }
        } else {
            stopTimer()
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

/// Nonisolated C callback for FSEventStream (dispatched on DispatchQueue.main).
private nonisolated func commentActivityFSEventsCallback(
    _ streamRef: ConstFSEventStreamRef,
    _ clientCallBackInfo: UnsafeMutableRawPointer?,
    _ numEvents: Int,
    _ eventPaths: UnsafeMutableRawPointer,
    _ eventFlags: UnsafePointer<FSEventStreamEventFlags>,
    _ eventIds: UnsafePointer<FSEventStreamEventId>
) {
    guard let info = clientCallBackInfo else { return }
    let monitor = Unmanaged<CommentActivity>.fromOpaque(info).takeUnretainedValue()
    MainActor.assumeIsolated {
        monitor.refreshAll()
    }
}
