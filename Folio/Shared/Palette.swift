import AppKit
import SwiftUI

/// The user-selectable accent colors (README "Design tokens", Settings board); green is the default.
enum AccentOption: String, CaseIterable, Identifiable {
    case system, blue, purple, pink, red, orange, green, graphite

    static let storageKey = "accent"

    static var current: AccentOption {
        AccentOption(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .green
    }

    var id: String { rawValue }

    /// `nsColor` as the app's current appearance resolves it, for the page.
    var hex: String {
        var c = NSColor.systemBlue
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            c = nsColor.usingColorSpace(.sRGB) ?? .systemBlue
        }
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }

    var label: String {
        switch self {
        case .system: "跟随系统"
        case .blue: "蓝色"
        case .purple: "紫色"
        case .pink: "粉色"
        case .red: "红色"
        case .orange: "橙色"
        case .green: "绿色"
        case .graphite: "石墨色"
        }
    }

    var color: Color { Color(nsColor: nsColor) }

    /// A dot in this color for menu items. Menus draw symbol images as templates in the app's tint, so a
    /// colored SF Symbol would come out in the app accent; this is a plain image.
    var swatch: NSImage {
        let color = nsColor
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    /// An earlier build wrote the accent into the app's `AppleAccentColor` default, which also recolored
    /// system UI such as folders in open panels. The accent is Folio's own UI only; drop that default.
    static func removeSystemOverride() {
        UserDefaults.standard.removeObject(forKey: "AppleAccentColor")
    }

    /// The system colors, so the palette follows the OS (macOS 26 moved blue to #0088FF, for one).
    var nsColor: NSColor {
        switch self {
        case .system: .controlAccentColor
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .pink: .systemPink
        case .red: .systemRed
        case .orange: .systemOrange
        case .green: .systemGreen
        case .graphite: .systemGray
        }
    }
}

enum Palette {
    /// Matches `--bg` in Web/style.css, so the reading area and the SwiftUI states around it are one surface.
    static let documentBackground = NSColor(name: "FolioDocumentBackground") { appearance in
        appearance.isDark
            ? NSColor(srgbRed: 30 / 255, green: 30 / 255, blue: 32 / 255, alpha: 1)
            : .white
    }

    /// The quiet fill for the open file in the sidebar and the title button while its menu is open.
    static let selection = NSColor(name: "FolioSelection") { appearance in
        appearance.isDark ? NSColor(white: 1, alpha: 0.1) : NSColor(white: 0, alpha: 0.065)
    }

    /// Background of the sidebar filter field.
    static let fieldFill = NSColor(name: "FolioFieldFill") { appearance in
        appearance.isDark ? NSColor(white: 1, alpha: 0.065) : NSColor(white: 0, alpha: 0.045)
    }

    /// A card in the right column, over the sidebar material.
    static let card = NSColor(name: "FolioCard") { appearance in
        appearance.isDark ? NSColor(white: 1, alpha: 0.05) : NSColor(white: 1, alpha: 0.6)
    }

    /// A pressed toolbar button (fills/secondary in the macOS 27 kit, #E6E6E6 on white).
    static let pressed = NSColor(name: "FolioPressed") { appearance in
        appearance.isDark ? NSColor(white: 1, alpha: 0.14) : NSColor(white: 0, alpha: 0.1)
    }

    static let separator = NSColor(name: "FolioSeparator") { appearance in
        appearance.isDark ? NSColor(white: 1, alpha: 0.13) : NSColor(white: 0, alpha: 0.1)
    }

    static let warning = NSColor(name: "FolioWarning") { appearance in
        appearance.isDark
            ? NSColor(srgbRed: 1, green: 0xB3 / 255, blue: 0x40 / 255, alpha: 1)
            : NSColor(srgbRed: 0xE0 / 255, green: 0x8A / 255, blue: 0, alpha: 1)
    }
}

extension Palette {
    /// Added and removed line counts (Timeline board), matching --add-fg and --del-fg in Web/style.css.
    static let added = NSColor(name: "FolioAdded") { appearance in
        appearance.isDark
            ? NSColor(srgbRed: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255, alpha: 1)
            : NSColor(srgbRed: 0x24 / 255, green: 0x8A / 255, blue: 0x3D / 255, alpha: 1)
    }

    static let removed = NSColor(name: "FolioRemoved") { appearance in
        appearance.isDark
            ? NSColor(srgbRed: 1, green: 0x69 / 255, blue: 0x61 / 255, alpha: 1)
            : NSColor(srgbRed: 0xD7 / 255, green: 0, blue: 0x15 / 255, alpha: 1)
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
}

extension View {
    /// The search fields' focus ring from the macOS 27 kit: a 3.5 pt halo in the accent at 25 % around a 1 pt line
    /// at 15 %, both outside the capsule.
    func focusRing(_ shown: Bool) -> some View {
        overlay {
            ZStack {
                Capsule().inset(by: -1.75).stroke(.tint.opacity(0.25), lineWidth: 3.5)
                Capsule().inset(by: -0.5).stroke(.tint.opacity(0.15), lineWidth: 1)
            }
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(false)
        }
        .animation(.easeOut(duration: 0.15), value: shown)
    }
}

extension Palette {
    private static func rgba(_ r: Int, _ g: Int, _ b: Int, _ a: Double) -> NSColor {
        NSColor(srgbRed: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, alpha: a)
    }

    private static func pair(_ name: String, light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: name) { $0.isDark ? dark : light }
    }

    /// Markup in the source view: "#", "**", list markers, link targets (Edit board).
    static let editorDim = pair("FolioEditorDim", light: rgba(60, 60, 67, 0.42), dark: rgba(235, 235, 245, 0.38))
    /// Line numbers.
    static let editorFaint = pair("FolioEditorFaint", light: rgba(60, 60, 67, 0.3), dark: rgba(235, 235, 245, 0.26))
    /// Inline code and code in code blocks; keywords and type names in code blocks.
    static let editorCode = pair("FolioEditorCode", light: rgba(0xA3, 0x50, 0x1E, 1), dark: rgba(0xF2, 0xA3, 0x6B, 1))
    static let editorKeyword = pair("FolioEditorKeyword", light: rgba(0x9B, 0x23, 0x93, 1), dark: rgba(0xFF, 0x7A, 0xB2, 1))
    static let editorType = pair("FolioEditorType", light: rgba(0x0B, 0x4F, 0x79, 1), dark: rgba(0x6B, 0xDF, 0xFF, 1))

    /// The change marks beside the line numbers: against git HEAD, or the version opened.
    static let changeModified = pair("FolioChangeModified", light: rgba(0, 122, 255, 0.55), dark: rgba(100, 160, 255, 0.75))
    static let changeAdded = pair("FolioChangeAdded", light: rgba(52, 199, 89, 0.75), dark: rgba(48, 209, 88, 0.8))
    static let changeRemoved = pair("FolioChangeRemoved", light: rgba(255, 59, 48, 0.7), dark: rgba(255, 105, 97, 0.85))
    /// Lines an agent just wrote (Agent board): the mark, and the tint that fades after two seconds.
    static let agentChange = pair("FolioAgentChange", light: rgba(0xAF, 0x52, 0xDE, 1), dark: rgba(0xBF, 0x5A, 0xF2, 1))
    static let agentWash = pair("FolioAgentWash", light: rgba(175, 82, 222, 0.12), dark: rgba(191, 90, 242, 0.18))
}
