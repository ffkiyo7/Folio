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

/// QSpace Pro when it is installed, otherwise Finder; Settings can pick Finder explicitly.
struct FileManagerApp: Identifiable, Equatable {
    let id: String
    let name: String
    let appURL: URL?

    private static let qspaceID = "com.jinghaoshe.qspace.pro"
    static let finder = FileManagerApp(id: "finder", name: "访达", appURL: nil)

    /// The choices Settings offers: the installed ones.
    static var available: [FileManagerApp] {
        var list: [FileManagerApp] = []
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: qspaceID) {
            list.append(FileManagerApp(id: qspaceID, name: "QSpace Pro", appURL: url))
        }
        list.append(finder)
        return list
    }

    static var current: FileManagerApp {
        let chosen = UserDefaults.standard.string(forKey: Prefs.Key.fileManager)
        let list = available
        return list.first { $0.id == chosen } ?? list[0]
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

    struct Choice: Identifiable, Hashable {
        let id: String
        let name: String
        let icon: NSImage
    }

    /// Installed editors from the list, plus the chosen one if it is not on it.
    static var choices: [Choice] {
        let ws = NSWorkspace.shared
        var ids = candidates
        if let chosen = UserDefaults.standard.string(forKey: storageKey), !chosen.isEmpty, !ids.contains(chosen) {
            ids.insert(chosen, at: 0)
        }
        return ids.compactMap { id in
            guard let url = ws.urlForApplication(withBundleIdentifier: id) else { return nil }
            let icon = ws.icon(forFile: url.path)
            icon.size = NSSize(width: 16, height: 16)
            return Choice(id: id, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), icon: icon)
        }
    }

    /// The bundle id in use: the chosen one, else the first installed candidate.
    static var currentID: String? {
        guard let url = appURL else { return nil }
        return Bundle(url: url)?.bundleIdentifier
    }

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

    /// Whether `other` is this folder or somewhere inside it.
    nonisolated func contains(_ other: URL) -> Bool {
        let base = path.hasSuffix("/") ? path : path + "/"
        return other.path == path || other.path.hasPrefix(base)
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
