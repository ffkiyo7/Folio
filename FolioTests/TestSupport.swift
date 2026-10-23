import AppKit
import XCTest
@testable import Folio

/// A fresh folder per test, removed afterwards.
final class TempFolder {
    let url: URL

    init() {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("FolioTests-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func write(_ name: String, _ text: String, encoding: String.Encoding = .utf8) -> URL {
        write(name, data: text.data(using: encoding)!)
    }

    @discardableResult
    func write(_ name: String, data: Data) -> URL {
        let file = url.appendingPathComponent(name)
        try! data.write(to: file)
        return file.standardizedFileURL
    }

    /// Like an editor or agent saving atomically: write a temp file, rename it over the original.
    func replaceAtomically(_ name: String, _ text: String) {
        let temp = url.appendingPathComponent(".\(name).tmp")
        try! Data(text.utf8).write(to: temp)
        _ = try! FileManager.default.replaceItemAt(url.appendingPathComponent(name), withItemAt: temp)
    }

    func append(_ name: String, _ text: String) {
        let handle = try! FileHandle(forWritingTo: url.appendingPathComponent(name))
        handle.seekToEndOfFile()
        handle.write(Data(text.utf8))
        try! handle.close()
    }

    func setModified(_ name: String, _ date: Date) {
        try! FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.appendingPathComponent(name).path)
    }
}

/// Polls the main run loop until the condition holds.
@MainActor
func waitUntil(_ what: String = "condition", timeout: TimeInterval = 5, _ condition: () async -> Bool,
               file: StaticString = #filePath, line: UInt = #line) async {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(20))
    }
    XCTFail("Timed out waiting for \(what)", file: file, line: line)
}

/// The test host shares the app's defaults domain: a test that shows, folds or moves the right column's cards starts
/// from its defaults and puts the user's own layout back afterwards.
@MainActor
final class SavedInspectorLayout {
    private static let keys = [InspectorSection.visibleKey, InspectorSection.orderKey]
    private let saved: [String: Any]

    init() {
        let own = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier!) ?? [:]
        saved = own.filter { Self.keys.contains($0.key) }
        for key in Self.keys { UserDefaults.standard.removeObject(forKey: key) }
    }

    func restore() {
        for key in Self.keys { UserDefaults.standard.set(saved[key], forKey: key) }
    }
}

/// A file dragged from another app (Finder, say) to a point in a window, for the drag methods of a drop target.
nonisolated final class FakeDrag: NSObject, NSDraggingInfo, @unchecked Sendable {
    let draggingPasteboard: NSPasteboard
    let draggingLocation: NSPoint
    private let target: NSWindow

    /// `point` is in `view`'s coordinates.
    @MainActor init(_ url: URL, at point: NSPoint, in view: NSView) {
        target = view.window!
        draggingLocation = view.convert(point, to: nil)
        let board = NSPasteboard(name: NSPasteboard.Name("FolioTests-\(UUID().uuidString)"))
        board.clearContents()
        board.writeObjects([url as NSURL])
        draggingPasteboard = board
    }

    deinit { draggingPasteboard.releaseGlobally() }

    var draggingDestinationWindow: NSWindow? { target }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .link, .generic] }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?,
                                classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    func resetSpringLoading() {}
}
