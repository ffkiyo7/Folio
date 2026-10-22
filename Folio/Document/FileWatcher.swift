import Foundation

/// Watches one file through its descriptor. Editors and agents often save atomically (write a new file, rename it
/// over the old one), which ends this descriptor; the watcher then reopens by path, and reports `.gone` only when
/// nothing comes back.
final class FileWatcher {
    enum Event { case changed, gone }

    private let url: URL
    private let onEvent: (Event) -> Void
    private var source: DispatchSourceFileSystemObject?
    private var retryWork: DispatchWorkItem?

    private static let retryDelays: [TimeInterval] = [0.05, 0.15, 0.4, 1.0]

    init(url: URL, onEvent: @escaping (Event) -> Void) {
        self.url = url
        self.onEvent = onEvent
    }

    isolated deinit {
        stop()
    }

    /// Returns false when the file cannot be opened.
    @discardableResult
    func start() -> Bool {
        stop()
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return false }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .delete, .rename, .revoke],
            queue: .main
        )
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.handle() }
        }
        src.setCancelHandler { close(fd) }
        source = src
        src.resume()
        return true
    }

    func stop() {
        retryWork?.cancel()
        retryWork = nil
        source?.cancel()
        source = nil
    }

    private func handle() {
        guard let source else { return }
        let flags = source.data
        if flags.contains(.delete) || flags.contains(.rename) || flags.contains(.revoke) {
            source.cancel()
            self.source = nil
            reopen(attempt: 0)
        } else {
            onEvent(.changed)
        }
    }

    private func reopen(attempt: Int) {
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if FileManager.default.fileExists(atPath: self.url.path), self.start() {
                    self.onEvent(.changed)
                } else if attempt + 1 < Self.retryDelays.count {
                    self.reopen(attempt: attempt + 1)
                } else {
                    self.onEvent(.gone)
                }
            }
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.retryDelays[attempt], execute: work)
    }
}
