import AppKit
import SwiftUI

/// The user-selectable accent colors (README "Design tokens"); green is the default.
enum AccentOption: String, CaseIterable, Identifiable {
    case blue, purple, orange, green

    static let storageKey = "accent"

    static var current: AccentOption {
        AccentOption(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .green
    }

    var id: String { rawValue }

    var hex: String {
        switch self {
        case .blue: "#007AFF"
        case .purple: "#AF52DE"
        case .orange: "#FF9500"
        case .green: "#34C759"
        }
    }

    var label: String {
        switch self {
        case .blue: "蓝色"
        case .purple: "紫色"
        case .orange: "橙色"
        case .green: "绿色"
        }
    }

    var color: Color { Color(nsColor: nsColor) }

    var nsColor: NSColor {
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

    static let separator = NSColor(name: "FolioSeparator") { appearance in
        appearance.isDark ? NSColor(white: 1, alpha: 0.13) : NSColor(white: 0, alpha: 0.1)
    }

    static let warning = NSColor(name: "FolioWarning") { appearance in
        appearance.isDark
            ? NSColor(srgbRed: 1, green: 0xB3 / 255, blue: 0x40 / 255, alpha: 1)
            : NSColor(srgbRed: 0xE0 / 255, green: 0x8A / 255, blue: 0, alpha: 1)
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
}
