import CoreServices
import Foundation
import Observation

struct FolderFile: Identifiable, Hashable {
    let url: URL
    let modified: Date
    var id: URL { url }
    var name: String { url.lastPathComponent }
}

/// Every openable file directly inside one folder, newest change first. Dotfiles are hidden.
@Observable
final class FolderModel {
    let url: URL
    private(set) var files: [FolderFile] = []

    /// Called after each refresh triggered by the file system.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var watcher: FSEventsWatcher?
    @ObservationIgnored private var refreshWork: DispatchWorkItem?

    init(url: URL) {
        self.url = url
        refresh()
        watcher = FSEventsWatcher(path: url.path) { [weak self] in self?.scheduleRefresh() }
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
            list.append(FolderFile(url: item.standardizedFileURL, modified: values.contentModificationDate ?? .distantPast))
        }
        list.sort { $0.modified != $1.modified ? $0.modified > $1.modified : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if list != files { files = list }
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

/// FSEvents for one folder, delivered on the main queue.
final class FSEventsWatcher {
    private var stream: FSEventStreamRef?
    fileprivate let handler: () -> Void

    init(path: String, handler: @escaping () -> Void) {
        self.handler = handler
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer)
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
    MainActor.assumeIsolated {
        guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
        Unmanaged<FSEventsWatcher>.fromOpaque(pointer).takeUnretainedValue().handler()
    }
}
