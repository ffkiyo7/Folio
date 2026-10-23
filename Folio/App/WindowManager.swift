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
        let window = NSWindow(contentViewController: hosting)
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
        window.minSize = NSSize(width: 520, height: 360)
        window.isReleasedWhenClosed = false
        window.title = model.title
        window.representedURL = model.fileURL
        super.init(window: window)
        window.delegate = self
        model.window = window
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func windowDidBecomeKey(_ notification: Notification) {
        WindowManager.shared.becameKey(self)
        Session.scheduleSave()
    }

    func windowDidMove(_ notification: Notification) { Session.scheduleSave() }
    func windowDidMiniaturize(_ notification: Notification) { Session.scheduleSave() }
    func windowDidEndLiveResize(_ notification: Notification) { Session.scheduleSave() }

    func windowWillClose(_ notification: Notification) {
        WindowManager.shared.closed(self)
    }
}
