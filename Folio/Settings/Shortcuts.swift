import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

/// A key with modifiers for a menu command, or for the reading keys typed in the page, one or two characters
/// with no modifier but ⇧ ("j", "gg", "G").
nonisolated struct Shortcut: Hashable, Sendable {
    struct Modifiers: OptionSet, Hashable, Sendable {
        let rawValue: Int
        static let command = Modifiers(rawValue: 1)
        static let option = Modifiers(rawValue: 2)
        static let control = Modifiers(rawValue: 4)
        static let shift = Modifiers(rawValue: 8)
    }

    /// A menu key equivalent (a lowercase letter, digit, symbol, or AppKit's function-key character for arrows
    /// and F-keys), or the characters typed for a reading key.
    var key: String
    var modifiers: Modifiers = []

    init(_ key: String, _ modifiers: Modifiers = []) {
        self.key = key
        self.modifiers = modifiers
    }

    /// Stored as "modifiers:key".
    init?(rawValue: String) {
        guard let colon = rawValue.firstIndex(of: ":"), let mods = Int(rawValue[..<colon]) else { return nil }
        let key = String(rawValue[rawValue.index(after: colon)...])
        guard !key.isEmpty else { return nil }
        self.init(key, Modifiers(rawValue: mods))
    }

    var rawValue: String { "\(modifiers.rawValue):\(key)" }

    /// "⌥⌘T", "⇧⌘[", "j", "gg".
    var display: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        if modifiers.isEmpty { return key }
        return s + Self.keyName(key)
    }

    static func keyName(_ key: String) -> String {
        if let name = names[key] { return name }
        if let scalar = key.unicodeScalars.first, key.unicodeScalars.count == 1,
           (0xF704...0xF70F).contains(scalar.value) {
            return "F\(scalar.value - 0xF704 + 1)"
        }
        return key.uppercased()
    }

    private static let names: [String: String] = [
        " ": "Space", "\r": "↩", "\t": "⇥", "\u{7F}": "⌫", "\u{8}": "⌫",
        "\u{F702}": "←", "\u{F703}": "→", "\u{F700}": "↑", "\u{F701}": "↓"
    ]

    /// For SwiftUI menu commands.
    var keyboardShortcut: KeyboardShortcut? {
        guard let character = key.first, key.count == 1 else { return nil }
        var mods: SwiftUI.EventModifiers = []
        if modifiers.contains(.command) { mods.insert(.command) }
        if modifiers.contains(.option) { mods.insert(.option) }
        if modifiers.contains(.control) { mods.insert(.control) }
        if modifiers.contains(.shift) { mods.insert(.shift) }
        return KeyboardShortcut(KeyEquivalent(character), modifiers: mods)
    }

    /// For NSMenuItem.
    var eventModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        return flags
    }

    /// A key press in the recorder, as a menu shortcut. ⇧ stays a modifier: ⇧⌘[ is "[" with ⇧ and ⌘.
    init?(menuEvent event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods: Modifiers = []
        if flags.contains(.command) { mods.insert(.command) }
        if flags.contains(.option) { mods.insert(.option) }
        if flags.contains(.control) { mods.insert(.control) }
        if flags.contains(.shift) { mods.insert(.shift) }
        guard let key = event.characters(byApplyingModifiers: [])?.lowercased(), key.count == 1 else { return nil }
        self.init(key, mods)
    }

    /// A key press in the recorder, as a reading key: the character typed (⇧ makes "G").
    init?(readingEvent event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.intersection([.command, .option, .control]).isEmpty,
              let key = event.characters, key.count == 1,
              let scalar = key.unicodeScalars.first, scalar.value >= 0x21, scalar.value < 0x7F
        else { return nil }
        self.init(key)
    }
}

/// Everything Settings › 快捷键 can change (docs/feature-plan.md §3), grouped as the tab shows them.
enum ShortcutAction: String, CaseIterable, Identifiable {
    case summonLauncher
    case open, openPath, save, openInEditor, reveal, copyPath, copyFileName, copyFolderPath, copyMarkdown, copyRichText, reload, toggleSource
    case bold, italic, link, comment
    case find, findNext, findPrevious, quickOpen, folderSearch
    case toggleSidebar, inspector, timeline, annotations, reviewMode, welcome
    case openInSplit, compare, closePane, focusLeft, focusRight, markDifferences
    case scrollDown, scrollUp, nextHeading, previousHeading, top, bottom

    var id: String { rawValue }

    enum Group: String, CaseIterable, Identifiable {
        case global, file, format, find, view, split, reading
        var id: String { rawValue }
        var title: String {
            switch self {
            case .global: "全局"
            case .file: "文件"
            case .format: "格式"
            case .find: "查找与跳转"
            case .view: "视图"
            case .split: "分屏"
            case .reading: "阅读"
            }
        }
        var actions: [ShortcutAction] { ShortcutAction.allCases.filter { $0.group == self } }
    }

    var group: Group {
        switch self {
        case .summonLauncher: .global
        case .open, .openPath, .save, .openInEditor, .reveal, .copyPath, .copyFileName, .copyFolderPath, .copyMarkdown, .copyRichText,
             .reload, .toggleSource: .file
        case .bold, .italic, .link, .comment: .format
        case .find, .findNext, .findPrevious, .quickOpen, .folderSearch: .find
        case .toggleSidebar, .inspector, .timeline, .annotations, .reviewMode, .welcome: .view
        case .openInSplit, .compare, .closePane, .focusLeft, .focusRight, .markDifferences: .split
        case .scrollDown, .scrollUp, .nextHeading, .previousHeading, .top, .bottom: .reading
        }
    }

    var title: String {
        switch self {
        case .summonLauncher: "唤出最近的文件夹"
        case .open: "打开…"
        case .openPath: "打开路径…"
        case .save: "存储"
        case .bold: "粗体"
        case .italic: "斜体"
        case .link: "链接"
        case .comment: "评论…"
        case .openInEditor: "在编辑器中打开"
        case .reveal: FileManagerApp.current.revealTitle
        case .copyPath: "拷贝路径"
        case .copyFileName: "拷贝文件名"
        case .copyFolderPath: "拷贝所在文件夹的路径"
        case .copyMarkdown: "拷贝为 Markdown"
        case .copyRichText: "拷贝全文为富文本"
        case .reload: "重新载入"
        case .toggleSource: "编辑"
        case .find: "查找"
        case .findNext: "查找下一个"
        case .findPrevious: "查找上一个"
        case .quickOpen: "快速跳转"
        case .folderSearch: "在文件夹中搜索"
        case .toggleSidebar: "显示/隐藏边栏"
        case .inspector: "显示/隐藏右侧栏"
        case .timeline: "时间线"
        case .annotations: "显示批注"
        case .reviewMode: "修订模式"
        case .welcome: "欢迎使用 Folio"
        case .openInSplit: "在分屏中打开…"
        case .compare: "与…对比…"
        case .closePane: "关闭当前窗格"
        case .focusLeft: "聚焦左边的窗格"
        case .focusRight: "聚焦右边的窗格"
        case .markDifferences: "标出差异"
        case .scrollDown: "向下滚动"
        case .scrollUp: "向上滚动"
        case .nextHeading: "下一个标题"
        case .previousHeading: "上一个标题"
        case .top: "到顶部"
        case .bottom: "到底部"
        }
    }

    var defaultShortcut: Shortcut? {
        switch self {
        case .summonLauncher: nil // KeyCombo.default, a system-wide hot key
        case .open: Shortcut("o", .command)
        case .openPath: Shortcut("o", [.command, .shift])
        case .save: Shortcut("s", .command)
        case .bold: Shortcut("b", .command)
        case .italic: Shortcut("i", .command)
        case .link: Shortcut("k", .command)
        case .comment: Shortcut("m", [.command, .shift])
        case .openInEditor: Shortcut("e", .command)
        case .reveal: Shortcut("r", [.command, .shift])
        case .copyPath: Shortcut("c", [.command, .option])
        case .copyFileName, .copyFolderPath, .copyRichText, .compare: nil
        case .copyMarkdown: Shortcut("c", [.command, .shift])
        case .reload: Shortcut("r", .command)
        case .toggleSource: Shortcut("u", .command)
        case .find: Shortcut("f", .command)
        case .findNext: Shortcut("g", .command)
        case .findPrevious: Shortcut("g", [.command, .shift])
        case .quickOpen: Shortcut("p", .command)
        case .folderSearch: Shortcut("f", [.command, .shift])
        case .toggleSidebar: Shortcut("s", [.command, .control])
        case .inspector: Shortcut("i", [.command, .option])
        case .timeline: Shortcut("t", [.command, .option])
        case .annotations: Shortcut("a", [.command, .option])
        case .reviewMode: Shortcut("r", [.command, .option])
        case .welcome: Shortcut("1", [.command, .shift])
        case .openInSplit: Shortcut("p", [.command, .option])
        case .closePane: Shortcut("w", .command)
        case .focusLeft: Shortcut("\u{F702}", [.command, .option])
        case .focusRight: Shortcut("\u{F703}", [.command, .option])
        case .markDifferences: Shortcut("d", [.command, .shift])
        case .scrollDown: Shortcut("j")
        case .scrollUp: Shortcut("k")
        case .nextHeading: Shortcut("]")
        case .previousHeading: Shortcut("[")
        case .top: Shortcut("gg")
        case .bottom: Shortcut("G")
        }
    }

    /// The name the renderer's key handler uses (tools/web/src/input.js).
    var pageName: String? {
        switch self {
        case .scrollDown: "down"
        case .scrollUp: "up"
        case .nextHeading: "next"
        case .previousHeading: "prev"
        case .top: "top"
        case .bottom: "bottom"
        default: nil
        }
    }

    var storageKey: String { "shortcut." + rawValue }
}

/// Why a recorded shortcut was refused.
enum ShortcutProblem: Equatable {
    case reserved
    case needsModifier
    case readingKeyOnly
    case taken(ShortcutAction)

    var message: String {
        switch self {
        case .reserved: "这是系统保留的快捷键"
        case .needsModifier: "需要带上 ⌘、⌥ 或 ⌃"
        case .readingKeyOnly: "阅读按键不能带 ⌘、⌥ 或 ⌃"
        case .taken(let action): "已被「\(action.title)」占用"
        }
    }
}

/// The shortcuts in effect: the defaults with the user's changes from Settings › 快捷键. Menu commands, context
/// menus and the page's reading keys all read them here, so a change applies at once.
@Observable
final class ShortcutStore {
    static let shared = ShortcutStore()

    /// The user's changes: action -> stored raw value, "" when turned off.
    private var overrides: [ShortcutAction: String] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        for action in ShortcutAction.allCases {
            if let raw = defaults.string(forKey: action.storageKey) { overrides[action] = raw }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults

    /// Reserved by the system or the standard Edit menu; ⌘W stays with "关闭当前窗格".
    static let reserved: [Shortcut: ShortcutAction?] = [
        Shortcut("q", .command): nil, Shortcut("w", .command): .closePane, Shortcut("h", .command): nil,
        Shortcut("m", .command): nil, Shortcut(",", .command): nil, Shortcut("\t", .command): nil,
        Shortcut("c", .command): nil, Shortcut("v", .command): nil, Shortcut("x", .command): nil,
        Shortcut("a", .command): nil, Shortcut("z", .command): nil, Shortcut("z", [.command, .shift]): nil
    ]

    func shortcut(for action: ShortcutAction) -> Shortcut? {
        guard let raw = overrides[action] else { return action.defaultShortcut }
        return Shortcut(rawValue: raw)
    }

    func keyboardShortcut(_ action: ShortcutAction) -> KeyboardShortcut? {
        shortcut(for: action)?.keyboardShortcut
    }

    func isCustomized(_ action: ShortcutAction) -> Bool {
        if action == .summonLauncher { return KeyCombo.current != KeyCombo.default }
        return overrides[action] != nil && shortcut(for: action) != action.defaultShortcut
    }

    /// Nil turns the shortcut off.
    func set(_ shortcut: Shortcut?, for action: ShortcutAction) {
        let raw = shortcut?.rawValue ?? ""
        if shortcut == action.defaultShortcut {
            overrides[action] = nil
            defaults.removeObject(forKey: action.storageKey)
        } else {
            overrides[action] = raw
            defaults.set(raw, forKey: action.storageKey)
        }
    }

    func reset(_ action: ShortcutAction) {
        if action == .summonLauncher {
            defaults.removeObject(forKey: KeyCombo.storageKey)
            HotKey.shared.registerStored()
            return
        }
        overrides[action] = nil
        defaults.removeObject(forKey: action.storageKey)
    }

    func resetAll() {
        for action in ShortcutAction.allCases { reset(action) }
    }

    /// The current assignments, for checking a new one against.
    var assignments: [ShortcutAction: Shortcut] {
        var all: [ShortcutAction: Shortcut] = [:]
        for action in ShortcutAction.allCases {
            if let shortcut = shortcut(for: action) { all[action] = shortcut }
        }
        return all
    }

    /// Reading keys for the page: renderer name -> characters.
    var readingKeys: [String: String] {
        var keys: [String: String] = [:]
        for action in ShortcutAction.Group.reading.actions {
            if let name = action.pageName, let shortcut = shortcut(for: action) { keys[name] = shortcut.key }
        }
        return keys
    }

    /// Whether `shortcut` can be given to `action`; nil when it can. `global` is the system-wide hot key, which
    /// would take the keys before any menu.
    static func problem(with shortcut: Shortcut, for action: ShortcutAction,
                                    assignments: [ShortcutAction: Shortcut], global: Shortcut? = nil) -> ShortcutProblem? {
        if action.group == .reading {
            if !shortcut.modifiers.subtracting(.shift).isEmpty { return .readingKeyOnly }
        } else if shortcut.modifiers.intersection([.command, .option, .control]).isEmpty {
            return .needsModifier
        }
        if let owner = reserved[shortcut], owner != action { return .reserved }
        if global == shortcut && action != .summonLauncher { return .taken(.summonLauncher) }
        for (other, existing) in assignments where other != action {
            if existing == shortcut { return .taken(other) }
            // A reading key that starts another ("g" and "gg") would never get to the second key.
            if action.group == .reading && other.group == .reading
                && (existing.key.hasPrefix(shortcut.key) || shortcut.key.hasPrefix(existing.key)) {
                return .taken(other)
            }
        }
        return nil
    }

    /// The system-wide hot key as a Shortcut, for conflicts with menu shortcuts.
    static var globalShortcut: Shortcut? { KeyCombo.current?.shortcut }
}

extension KeyCombo {
    /// The same keys as a menu shortcut, to compare against the menus.
    var shortcut: Shortcut {
        var mods: Shortcut.Modifiers = []
        if modifiers & UInt32(cmdKey) != 0 { mods.insert(.command) }
        if modifiers & UInt32(optionKey) != 0 { mods.insert(.option) }
        if modifiers & UInt32(controlKey) != 0 { mods.insert(.control) }
        if modifiers & UInt32(shiftKey) != 0 { mods.insert(.shift) }
        let names = ["Space": " ", "↩": "\r", "⇥": "\t", "⌫": "\u{7F}", "←": "\u{F702}", "→": "\u{F703}",
                     "↑": "\u{F700}", "↓": "\u{F701}"]
        let key = names[key] ?? key.lowercased()
        return Shortcut(key, mods)
    }
}

/// A menu item whose key equivalent comes from Settings › 快捷键.
func ActionMenuItem(_ title: String, shortcut action: ShortcutAction, image: NSImage? = nil,
                    handler: @escaping () -> Void) -> NSMenuItem {
    let shortcut = ShortcutStore.shared.shortcut(for: action)
    return ActionMenuItem(title, key: shortcut?.key ?? "", modifiers: shortcut?.eventModifiers ?? [], image: image, handler: handler)
}
