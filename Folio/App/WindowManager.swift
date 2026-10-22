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

    /// Folders always get a new window; a file already open somewhere brings that window forward.
    func open(_ urls: [URL]) {
        for url in urls {
            let url = url.standardizedFileURL
            if !url.isDirectory, let existing = controllers.first(where: { $0.model.fileURL == url }) {
                existing.showWindow(nil)
                existing.window?.makeKeyAndOrderFront(nil)
            } else {
                openInNewWindow(url)
            }
        }
        NSApp.activate()
    }

    func openInNewWindow(_ url: URL) {
        let controller = ReaderWindowController(model: ReaderModel(url: url))
        if let last = controllers.last?.window, let window = controller.window {
            window.setFrameTopLeftPoint(window.cascadeTopLeft(from: NSPoint(x: last.frame.minX, y: last.frame.maxY)))
        } else {
            controller.window?.center()
        }
        controllers.append(controller)
        controller.showWindow(nil)
        WelcomeWindowController.close()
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
        hosting.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.tabbingIdentifier = "FolioReader"
        window.setContentSize(NSSize(width: 1200, height: 780))
        window.minSize = NSSize(width: 520, height: 360)
        window.isReleasedWhenClosed = false
        window.title = model.title
        window.representedURL = model.fileURL
        // Clear so a window opacity below 100 % can show the desktop; the content paints its own background.
        window.backgroundColor = .clear
        super.init(window: window)
        window.delegate = self
        model.window = window
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func windowDidBecomeKey(_ notification: Notification) {
        WindowManager.shared.becameKey(self)
    }

    func windowWillClose(_ notification: Notification) {
        WindowManager.shared.closed(self)
    }
}
