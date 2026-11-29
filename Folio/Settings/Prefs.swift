import AppKit
import SwiftUI

/// Settings values (Settings board). Views bind them with @AppStorage; the model reads them through here.
enum Prefs {
    enum Key {
        /// 启动时显示: true for 上次的窗口, false for 欢迎页.
        static let restoreSession = "restoreSession"
        static let autoCopy = "autoCopy"
        static let autoReload = "autoReload"
        static let afterReload = "afterReload"
        static let reloadNotice = "reloadNotice"
        static let linkTarget = "linkTarget"
        static let fileManager = "fileManager"
        static let theme = "theme"
        static let windowOpacity = "windowOpacity"
        static let bodyFont = "bodyFont"
        static let fontSize = "fontSize"
        static let lineWidth = "lineWidth"
        /// Empty: follow the app's accent.
        static let documentAccent = "documentAccent"
        static let editorAutosave = "editorAutosave"
        static let editorLineNumbers = "editorLineNumbers"
        static let editorSpellCheck = "editorSpellCheck"
        static let editorAlignTables = "editorAlignTables"
        static let commentAuthor = "commentAuthor"
        static let reviewMode = "reviewMode"
        static let commentPromptLanguage = "commentPromptLanguage"
        static let editorFocusMode = "editorFocusMode"
        static let editorTypewriter = "editorTypewriter"
    }

    enum CommentPromptLanguage: String, CaseIterable, Identifiable {
        case zhHans = "zh-Hans"
        case en = "en"
        var id: String { rawValue }
        var label: String { self == .zhHans ? "简体中文" : "English" }
    }

    /// Where the reading position goes after the file changes on disk.
    enum AfterReload: String, CaseIterable, Identifiable {
        case keep, jump, end
        var id: String { rawValue }
        var label: String {
            switch self {
            case .keep: "保持位置"
            case .jump: "跳到改动处"
            case .end: "跟随到末尾"
            }
        }
    }

    enum LinkTarget: String, CaseIterable, Identifiable {
        case current, newWindow
        var id: String { rawValue }
        var label: String { self == .current ? "在当前窗口打开" : "在新窗口打开" }
    }

    enum Theme: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }
        var label: String {
            switch self {
            case .system: "跟随系统"
            case .light: "浅色"
            case .dark: "深色"
            }
        }
        var appearance: NSAppearance? {
            switch self {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
        }
    }

    enum BodyFont: String, CaseIterable, Identifiable {
        case sans, serif
        var id: String { rawValue }
        var label: String { self == .sans ? "无衬线" : "衬线" }
        var font: Font {
            self == .sans ? .system(size: 15) : .system(size: 15, design: .serif)
        }
    }

    enum LineWidth: String, CaseIterable, Identifiable {
        case narrow, medium, wide
        var id: String { rawValue }
        var label: String {
            switch self {
            case .narrow: "窄"
            case .medium: "适中"
            case .wide: "宽"
            }
        }
        /// Maximum width of the Markdown and plain-text column, padding included.
        var points: Int {
            switch self {
            case .narrow: 620
            case .medium: 720
            case .wide: 900
            }
        }
    }

    private static var defaults: UserDefaults { .standard }

    private static func bool(_ key: String, default value: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? value : defaults.bool(forKey: key)
    }

    private static func value<T: RawRepresentable>(_ key: String, default value: T) -> T where T.RawValue == String {
        defaults.string(forKey: key).flatMap { T(rawValue: $0) } ?? value
    }

    static var restoreSession: Bool { bool(Key.restoreSession, default: true) }
    /// 选中文字后自动拷贝: a mouse selection in a document is copied as ⌘C would.
    static var autoCopy: Bool { bool(Key.autoCopy, default: false) }
    static var autoReload: Bool { bool(Key.autoReload, default: true) }
    static var reloadNotice: Bool { bool(Key.reloadNotice, default: true) }
    static var afterReload: AfterReload { value(Key.afterReload, default: .keep) }
    static var linkTarget: LinkTarget { value(Key.linkTarget, default: .current) }
    static var theme: Theme { value(Key.theme, default: .system) }
    static var bodyFont: BodyFont { value(Key.bodyFont, default: .sans) }
    static var lineWidth: LineWidth { value(Key.lineWidth, default: .medium) }
    static var fontSize: Double {
        let size = defaults.double(forKey: Key.fontSize)
        return size == 0 ? 15 : min(max(size, 13), 20)
    }
    /// 停止输入后自动保存: off, ⌘S saves (docs/editing-spec.md D2).
    static var editorAutosave: Bool { bool(Key.editorAutosave, default: false) }
    static var editorLineNumbers: Bool { bool(Key.editorLineNumbers, default: true) }
    /// Red underlines only, never a correction; off by default (docs/editing-spec.md §1.5).
    static var editorSpellCheck: Bool { bool(Key.editorSpellCheck, default: false) }
    /// Lining up a table's columns once the caret leaves it, only a table just edited (D11); on by default.
    static var editorAlignTables: Bool { bool(Key.editorAlignTables, default: true) }
    /// 视图 › 专注模式 and 打字机滚动 (docs/editing-spec.md §1.4), off until turned on.
    static var editorFocusMode: Bool { bool(Key.editorFocusMode, default: false) }
    static var editorTypewriter: Bool { bool(Key.editorTypewriter, default: false) }
    /// The name comments are signed with (docs/editing-spec.md §4.5).
    static var commentAuthor: String {
        let name = (defaults.string(forKey: Key.commentAuthor) ?? "").trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"[\s:]"#, with: "", options: .regularExpression)
        return name.isEmpty ? "ruru" : name
    }
    /// App-wide review mode toggle, synced across windows (docs/review-mode-spec.md §1.1 D1).
    static var reviewMode: Bool {
        get { bool(Key.reviewMode, default: false) }
        set { defaults.set(newValue, forKey: Key.reviewMode) }
    }
    /// Prompt template language for copying open comments to an Agent (docs/review-mode-spec.md §2.3 D4).
    static var commentPromptLanguage: CommentPromptLanguage {
        value(Key.commentPromptLanguage, default: .zhHans)
    }
    /// 100: the reading area is opaque; lower lets the desktop show through.
    static var windowOpacity: Double {
        defaults.object(forKey: Key.windowOpacity) == nil ? 100 : min(max(defaults.double(forKey: Key.windowOpacity), 40), 100)
    }

    /// Links, search highlights and the selection inside documents; nil follows the app's accent.
    static var documentAccent: AccentOption? {
        defaults.string(forKey: Key.documentAccent).flatMap { AccentOption(rawValue: $0) }
    }

    static var documentAccentHex: String { (documentAccent ?? AccentOption.current).hex }

    /// Body text settings for the renderer.
    static var pageStyle: PageStyle {
        PageStyle(font: bodyFont, size: fontSize, width: lineWidth.points, opacity: windowOpacity / 100)
    }

    static func applyTheme() {
        NSApp.appearance = theme.appearance
    }
}
