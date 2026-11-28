import CoreServices
import Foundation
import Observation

struct FolderFile: Identifiable, Hashable {
    let url: URL
    let modified: Date
    var id: URL { url }
    var name: String { url.lastPathComponent }
}

/// Every openable file directly inside one folder, newest change first. Dotfiles are hidden, and so are files
/// without an extension that do not start like text (executables).
@Observable
final class FolderModel {
    let url: URL
    private(set) var files: [FolderFile] = []

    /// The open file, listed even when it is a dotfile (docs/editing-spec.md §6.2); other dotfiles stay hidden.
    var shownHidden: URL? {
        didSet { if shownHidden != oldValue { refresh() } }
    }

    /// Called after each refresh triggered by the file system.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var watcher: FSEventsWatcher?
    @ObservationIgnored private var refreshWork: DispatchWorkItem?
    /// Extensionless files already sniffed, by modification date.
    @ObservationIgnored private var sniffed: [URL: (modified: Date, isText: Bool)] = [:]

    init(url: URL) {
        self.url = url
        refresh()
        watcher = FSEventsWatcher(path: url.path) { [weak self] paths in
            guard let self, Self.concerns(paths, folder: self.url) else { return }
            self.scheduleRefresh()
        }
    }

    var name: String { FileManager.default.displayName(atPath: url.path) }

    var newestFile: FolderFile? { files.first }

    func refresh() {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        let items = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        )) ?? []
        var list: [FolderFile] = []
        for item in items {
            guard let values = try? item.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  FileKind.isOpenable(item) else { continue }
            let modified = values.contentModificationDate ?? .distantPast
            if item.pathExtension.isEmpty && !isText(item, modified: modified) { continue }
            list.append(FolderFile(url: item.standardizedFileURL, modified: modified))
        }
        if let hidden = shownHidden, hidden.deletingLastPathComponent().standardizedFileURL == url.standardizedFileURL,
           !list.contains(where: { $0.url == hidden }),
           let values = try? hidden.resourceValues(forKeys: Set(keys)), values.isRegularFile == true {
            list.append(FolderFile(url: hidden, modified: values.contentModificationDate ?? .distantPast))
        }
        list.sort { $0.modified != $1.modified ? $0.modified > $1.modified : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if list != files { files = list }
    }

    private func isText(_ url: URL, modified: Date) -> Bool {
        if let known = sniffed[url], known.modified == modified { return known.isText }
        let isText = TextLoader.startsLikeText(url)
        sniffed[url] = (modified, isText)
        return isText
    }

    /// Whether file system events at `paths` can change the listing: something directly inside the folder, or the
    /// folder itself (or one above it) changed. Writes deeper down (build output, node_modules) cannot.
    nonisolated static func concerns(_ paths: [String], folder: URL) -> Bool {
        func normal(_ path: String) -> String {
            (path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path).lowercased()
        }
        // FSEvents reports real paths (/private/var for /var, which resolvingSymlinksInPath leaves as it is);
        // the volume is usually case-insensitive.
        var roots: Set<String> = [normal(folder.path)]
        if let real = realpath(folder.path, nil) {
            roots.insert(normal(String(cString: real)))
            free(real)
        }
        return paths.contains { raw in
            let path = normal(raw)
            if roots.contains(normal((path as NSString).deletingLastPathComponent)) { return true }
            return roots.contains { $0 == path || $0.hasPrefix(path == "/" ? "/" : path + "/") }
        }
    }

    private func scheduleRefresh() {
        refreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.refresh()
                self?.onChange?()
            }
        }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }
}

/// FSEvents for one folder and everything below it, delivered on the main queue with the paths that changed.
final class FSEventsWatcher {
    private var stream: FSEventStreamRef?
    fileprivate let handler: ([String]) -> Void

    init(path: String, handler: @escaping ([String]) -> Void) {
        self.handler = handler
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot |
                                             kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagUseCFTypes)
        guard let stream = FSEventStreamCreate(
            nil, fsEventsCallback, &context, [path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1, flags
        ) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    isolated deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}

private nonisolated func fsEventsCallback(
    _ stream: ConstFSEventStreamRef, _ info: UnsafeMutableRawPointer?, _ count: Int,
    _ paths: UnsafeMutableRawPointer, _ flags: UnsafePointer<FSEventStreamEventFlags>, _ ids: UnsafePointer<FSEventStreamEventId>
) {
    guard let info else { return }
    let address = UInt(bitPattern: info)
    // With kFSEventStreamCreateFlagUseCFTypes the paths are a CFArray of CFString.
    let changed = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
    MainActor.assumeIsolated {
        guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
        Unmanaged<FSEventsWatcher>.fromOpaque(pointer).takeUnretainedValue().handler(changed)
    }
}
