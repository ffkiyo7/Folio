import AppKit
import UniformTypeIdentifiers

enum Pasteboard {
    static func copy(_ string: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(string, forType: .string)
    }

    static func copy(html: String, plain: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.declareTypes([.html, .string], owner: nil)
        pb.setString(html, forType: .html)
        pb.setString(plain, forType: .string)
    }
}

/// QSpace Pro when it is installed, otherwise Finder.
struct FileManagerApp {
    let name: String
    let appURL: URL?

    private static let qspaceID = "com.jinghaoshe.qspace.pro"

    static var current: FileManagerApp {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: qspaceID) {
            return FileManagerApp(name: "QSpace Pro", appURL: url)
        }
        return FileManagerApp(name: "访达", appURL: nil)
    }

    var revealTitle: String { "在 \(name) 中显示" }

    var icon: NSImage {
        let path = appURL?.path ?? "/System/Library/CoreServices/Finder.app"
        let image = NSWorkspace.shared.icon(forFile: path)
        image.size = NSSize(width: 16, height: 16)
        return image
    }

    /// Shows the item selected in its folder.
    func reveal(_ url: URL) {
        guard let appURL else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Opens a folder itself, for the folder rows of the path menu.
    func open(folder url: URL) {
        guard let appURL else {
            NSWorkspace.shared.open(url)
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
    }
}

enum ExternalEditor {
    static let storageKey = "editorBundleID"

    /// Used in this order when no editor is chosen in Settings.
    private static let candidates = [
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "dev.zed.Zed",
        "com.sublimetext.4",
        "com.panic.Nova",
        "com.barebones.bbedit",
        "com.macromates.TextMate",
        "com.apple.TextEdit"
    ]

    static var appURL: URL? {
        let ws = NSWorkspace.shared
        if let id = UserDefaults.standard.string(forKey: storageKey), !id.isEmpty,
           let url = ws.urlForApplication(withBundleIdentifier: id) {
            return url
        }
        return candidates.lazy.compactMap { ws.urlForApplication(withBundleIdentifier: $0) }.first
    }

    static func open(_ url: URL) {
        guard let app = appURL else {
            NSWorkspace.shared.open(url)
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}

enum FileIcons {
    private static var cache: [String: NSImage] = [:]

    /// The system's icon for the file's type, the same one Finder and QSpace Pro show.
    static func icon(for url: URL) -> NSImage {
        let ext = url.pathExtension.lowercased()
        if let image = cache[ext] { return image }
        let type = UTType(filenameExtension: ext) ?? .plainText
        let image = NSWorkspace.shared.icon(for: ext.isEmpty ? .plainText : type)
        cache[ext] = image
        return image
    }
}

extension URL {
    /// `~/Developer/personal/Folio` style.
    var abbreviatedPath: String { (path as NSString).abbreviatingWithTildeInPath }

    var isDirectory: Bool {
        (try? resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }
}

/// Menu items that run a closure, for menus built in code. The item keeps its target alive.
private final class MenuAction: NSObject {
    let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func run() { handler() }
}

func ActionMenuItem(
    _ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command, image: NSImage? = nil,
    handler: @escaping () -> Void
) -> NSMenuItem {
    let action = MenuAction(handler)
    let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: key)
    item.keyEquivalentModifierMask = modifiers
    item.target = action
    item.representedObject = action
    item.image = image
    return item
}

extension NSImage {
    static func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }
}
