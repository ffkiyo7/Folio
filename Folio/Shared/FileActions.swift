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

    /// The file's format icon, `size` points square. For the formats Folio reads, drawn the way macOS draws a
    /// type's icon (a blank page, the format's glyph, its extension below): with Folio as their default app the
    /// system only has the plain-text page for them, since Folio declares no document icons. Other files, plain
    /// text included, get the system's icon, the one Finder shows.
    static func icon(for url: URL, size: CGFloat) -> NSImage {
        let ext = url.pathExtension.lowercased()
        guard let glyph = glyph(for: url) else {
            if let image = cache[ext] { return image }
            let image = NSWorkspace.shared.icon(for: ext.isEmpty ? .plainText : UTType(filenameExtension: ext) ?? .plainText)
            cache[ext] = image
            return image
        }
        let key = "\(glyph.symbol)|\(ext)|\(size)"
        if let image = cache[key] { return image }
        let image = drawn(glyph, label: ext.uppercased(), size: size)
        cache[key] = image
        return image
    }

    private struct Glyph {
        let symbol: String
        var color = NSColor(white: 0.5, alpha: 1)
    }

    /// Formats whose system icon is already their own (CoreTypes, or the app that shows them).
    private static let systemIcons: Set<String> = [
        "csv", "tsv", "plist", "entitlements", "html", "htm", "xhtml", "svg", "xib", "storyboard"
    ]

    private static func glyph(for url: URL) -> Glyph? {
        switch FileKind(url: url) {
        case .text: return nil
        case .markdown: return Glyph(symbol: "number")
        case .log: return Glyph(symbol: "list.bullet.rectangle")
        case .code(let language, _):
            guard !systemIcons.contains(url.pathExtension.lowercased()) else { return nil }
            switch language {
            case "swift": return Glyph(symbol: "swift", color: NSColor(srgbRed: 0.94, green: 0.32, blue: 0.22, alpha: 1))
            case "json": return Glyph(symbol: "curlybraces")
            case "yaml", "ini", "properties": return Glyph(symbol: "list.bullet.indent")
            case "bash", "powershell", "dos": return Glyph(symbol: "terminal")
            default: return Glyph(symbol: "chevron.left.forwardslash.chevron.right")
            }
        }
    }

    /// Below 24 points the extension couldn't be read, so the glyph takes its room.
    private static func drawn(_ glyph: Glyph, label: String, size: CGFloat) -> NSImage {
        let page = NSWorkspace.shared.icon(for: .data)
        let labelled = size >= 24 && !label.isEmpty
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            page.draw(in: rect)
            let side = rect.width * (labelled ? 0.34 : 0.46)
            let config = NSImage.SymbolConfiguration(pointSize: side, weight: labelled ? .regular : .semibold)
                .applying(.init(paletteColors: [labelled ? glyph.color : glyph.color.blended(withFraction: 0.15, of: .black) ?? glyph.color]))
            if let symbol = NSImage(systemSymbolName: glyph.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                let scale = side / max(symbol.size.width, symbol.size.height)
                let w = symbol.size.width * scale, h = symbol.size.height * scale
                let centerY = rect.minY + rect.height * (labelled ? 0.55 : 0.46)
                symbol.draw(in: NSRect(x: rect.midX - w / 2, y: centerY - h / 2, width: w, height: h))
            }
            if labelled {
                let text = label as NSString
                var fontSize = rect.width * 0.13
                var attributes: [NSAttributedString.Key: Any] = [:]
                repeat {
                    attributes = [.font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
                                  .foregroundColor: NSColor(white: 0.55, alpha: 1)]
                    fontSize -= 0.5
                } while text.size(withAttributes: attributes).width > rect.width * 0.56 && fontSize > 4
                let textSize = text.size(withAttributes: attributes)
                text.draw(at: NSPoint(x: rect.midX - textSize.width / 2, y: rect.minY + rect.height * 0.17), withAttributes: attributes)
            }
            return true
        }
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

/// Open panels show hidden files when the last one did (⇧⌘. in the panel), so a file under `.claude/` stays a
/// click away (docs/editing-spec.md §6.2).
enum OpenPanels {
    private static let key = "openPanelShowsHiddenFiles"

    static func make() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.showsHiddenFiles = UserDefaults.standard.bool(forKey: key)
        return panel
    }

    /// After the panel closes, whichever way.
    static func remember(_ panel: NSOpenPanel) {
        UserDefaults.standard.set(panel.showsHiddenFiles, forKey: key)
    }
}
