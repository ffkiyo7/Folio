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

    var hex: String {
        switch self {
        case .system:
            let c = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
            return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
        case .blue: return "#007AFF"
        case .purple: return "#AF52DE"
        case .pink: return "#FF2D55"
        case .red: return "#FF3B30"
        case .orange: return "#FF9500"
        case .green: return "#34C759"
        case .graphite: return "#8E8E93"
        }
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

    var nsColor: NSColor {
        if self == .system { return .controlAccentColor }
        let v = Int(hex.dropFirst(), radix: 16) ?? 0
        return NSColor(
            srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
            green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255,
            alpha: 1
        )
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
