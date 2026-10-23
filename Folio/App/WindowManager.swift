import AppKit
import Observation
import SwiftUI

/// Owns the reading windows and routes open requests (Finder, Dock, `open`, drops, links) to them.
@Observable
final class WindowManager {
    static let shared = WindowManager()

    @ObservationIgnored private var controllers: [ReaderWindowController] = []
    /// The model of the key reading window, for menu commands.
    private(set) var keyModel: ReaderModel?

    var hasWindows: Bool { !controllers.isEmpty }
    /// Windows closing because the app quits stay in the saved session.
    @ObservationIgnored var isTerminating = false

    /// Folders always get a new window; a file already open in a pane somewhere brings that window forward and
    /// focuses the pane.
    func open(_ urls: [URL]) {
        for url in urls {
            let url = url.standardizedFileURL
            if !url.isDirectory, let existing = controllers.first(where: { $0.model.pane(showing: url) != nil }) {
                existing.showWindow(nil)
                existing.window?.makeKeyAndOrderFront(nil)
                if let pane = existing.model.pane(showing: url) { existing.model.select(pane) }
            } else {
                openInNewWindow(url)
            }
        }
        NSApp.activate()
    }

    /// `frame`, `anchor` and `root` put a restored window back where it was.
    @discardableResult
    func openInNewWindow(_ url: URL, frame: NSRect? = nil, anchor: ReaderModel.Anchor? = nil, root: URL? = nil) -> ReaderModel {
        let model = ReaderModel(url: url, root: root)
        model.restoreAnchor = anchor
        let controller = ReaderWindowController(model: model)
        if let frame, let window = controller.window, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) {
            window.setFrame(frame, display: false)
        } else if let last = controllers.last?.window, let window = controller.window {
            window.setFrameTopLeftPoint(window.cascadeTopLeft(from: NSPoint(x: last.frame.minX, y: last.frame.maxY)))
        } else {
            controller.window?.center()
        }
        controllers.append(controller)
        controller.showWindow(nil)
        WelcomeWindowController.close()
        return model
    }

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "打开"
        panel.begin { response in
            guard response == .OK else { return }
            MainActor.assumeIsolated { self.open(panel.urls) }
        }
    }

    fileprivate func closed(_ controller: ReaderWindowController) {
        controllers.removeAll { $0 === controller }
        if keyModel === controller.model { keyModel = nil }
        guard !isTerminating else { return }
        Session.scheduleSave()
        // Closing the last file goes back to the welcome window rather than leaving the app with no window.
        if controllers.isEmpty { WelcomeWindowController.show() }
    }

    fileprivate func becameKey(_ controller: ReaderWindowController) {
        keyModel = controller.model
    }
}

final class ReaderWindowController: NSWindowController, NSWindowDelegate {
    let model: ReaderModel

    init(model: ReaderModel) {
        self.model = model
        let hosting = NSHostingController(rootView: ReaderView(model: model))
        hosting.sceneBridgingOptions = [.title]
        let window = ReaderWindow(contentViewController: hosting)
        window.model = model
        window.registerForDraggedTypes([.fileURL])
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        // No toolbar: the sidebar runs to the top edge and the header row (ReaderHeader) takes the title bar's place.
        window.titlebarAppearsTransparent = true
        // The header and search field sit in the title bar's band, where the window server would move the
        // window on any drag, including one selecting text in the field. Only the empty areas that carry
        // WindowDragArea move it.
        window.isMovable = false
        window.tabbingIdentifier = "FolioReader"
        window.setContentSize(NSSize(width: 1200, height: 780))
        window.minSize = NSSize(width: PaneLayout.minReadingWidth(panes: 1), height: 360)
        window.isReleasedWhenClosed = false
        window.title = model.title
        window.representedURL = model.fileURL
        super.init(window: window)
        window.delegate = self
        model.window = window
        model.layoutColumns()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func windowDidBecomeKey(_ notification: Notification) {
        WindowManager.shared.becameKey(self)
        Session.scheduleSave()
    }

    func windowDidResize(_ notification: Notification) { model.layoutColumns() }
    func windowDidMove(_ notification: Notification) { Session.scheduleSave() }
    func windowDidMiniaturize(_ notification: Notification) { Session.scheduleSave() }
    func windowDidEndLiveResize(_ notification: Notification) { Session.scheduleSave() }

    func windowWillClose(_ notification: Notification) {
        WindowManager.shared.closed(self)
    }
}

/// A reading window takes dropped files itself (DragDrop board): none of its views is a drop target, so a drag over
/// the sidebar, the page or the right column comes here (SwiftUI's onDrop would only see drags over its own
/// drawing, never over the web views). A file's drop point decides whether it replaces a pane's file or opens a new
/// pane beside it (PaneLayout.zone); folders open in a new window. Taken as a generic drop where the source allows
/// one, so the system draws no green + badge on the pointer and ReaderView draws one in the accent color.
final class ReaderWindow: NSWindow, NSDraggingDestination {
    weak var model: ReaderModel?

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = Self.urls(sender)
        guard !urls.isEmpty, let model else { return [] }
        model.dragEntered(urls.first, at: point(sender))
        return operation(sender)
    }

    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let model, model.isDropTargeted else { return [] }
        model.dragMoved(to: point(sender))
        return operation(sender)
    }

    func draggingExited(_ sender: NSDraggingInfo?) {
        model?.dragEnded()
    }

    func draggingEnded(_ sender: NSDraggingInfo) {
        if model?.isDropTargeted == true { model?.dragEnded() }
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = Self.urls(sender)
        guard !urls.isEmpty, let model else { return false }
        model.drop(urls, at: point(sender))
        return true
    }

    private static func urls(_ sender: NSDraggingInfo) -> [URL] {
        sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    /// The pointer in ReaderView's coordinate space: from the window's top left, as the content runs under the title bar.
    private func point(_ sender: NSDraggingInfo) -> CGPoint {
        let location = sender.draggingLocation
        return CGPoint(x: location.x, y: (contentView?.bounds.height ?? frame.height) - location.y)
    }

    private func operation(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingSourceOperationMask.contains(.generic) ? .generic : .copy
    }
}
