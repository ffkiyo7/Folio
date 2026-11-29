import AppKit
import Collaboration
import SwiftUI

/// User system avatar and built-in Agent brand icons/colors (docs/review-mode-spec.md §1.5).
enum CommentAvatars {
    enum Brand: String, Equatable, Sendable {
        case claude, codex, gemini, cursor, other

        static func match(_ author: String) -> Brand {
            let lower = author.trimmingCharacters(in: .whitespaces).lowercased()
            if lower.hasPrefix("claude") { return .claude }
            if lower.hasPrefix("codex") || lower.hasPrefix("openai") { return .codex }
            if lower.hasPrefix("gemini") || lower.hasPrefix("antigravity") { return .gemini }
            if lower.hasPrefix("cursor") { return .cursor }
            return .other
        }

        var nsColor: NSColor {
            switch self {
            case .claude: NSColor(srgbRed: 0xD9 / 255.0, green: 0x77 / 255.0, blue: 0x57 / 255.0, alpha: 1)
            case .codex: NSColor(srgbRed: 0x20 / 255.0, green: 0x21 / 255.0, blue: 0x23 / 255.0, alpha: 1)
            case .gemini: NSColor(srgbRed: 0x5B / 255.0, green: 0x6C / 255.0, blue: 0xF9 / 255.0, alpha: 1)
            case .cursor: NSColor(srgbRed: 0x4F / 255.0, green: 0x46 / 255.0, blue: 0xE5 / 255.0, alpha: 1)
            case .other: Palette.agentChange
            }
        }

        var color: Color { Color(nsColor: nsColor) }

        var symbolName: String? {
            switch self {
            case .claude: "asterisk"
            case .codex: "hexagon"
            case .gemini: "sparkle"
            case .cursor: "cursorarrow"
            case .other: nil
            }
        }
    }

    /// Friendly display name for status lines (`claude` → `Claude`, `codex` → `Codex`, etc.).
    static func displayName(_ agent: String) -> String {
        let trimmed = agent.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "Agent" }
        let lower = trimmed.lowercased()
        switch lower {
        case "claude": return "Claude"
        case "codex": return "Codex"
        case "openai": return "OpenAI"
        case "gemini": return "Gemini"
        case "antigravity": return "Antigravity"
        case "cursor": return "Cursor"
        default: return trimmed
        }
    }

    private struct CachedUserAvatar {
        let image: NSImage?
        let dataURL: String?
    }

    private static let cachedUser: CachedUserAvatar = loadUserAvatar()

    /// Current macOS login user's picture, if available.
    static var userImage: NSImage? { cachedUser.image }

    /// Small PNG data URL (48×48) for the WebView avatar cluster; nil when unavailable.
    static var userAvatarDataURL: String? { cachedUser.dataURL }

    private static func loadUserAvatar() -> CachedUserAvatar {
        guard let identity = CBIdentity(name: NSUserName(), authority: .default()),
              let raw = identity.image, raw.size.width > 0, raw.size.height > 0 else {
            return CachedUserAvatar(image: nil, dataURL: nil)
        }
        let target = NSSize(width: 48, height: 48)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 48, pixelsHigh: 48, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)
        guard let rep else { return CachedUserAvatar(image: raw, dataURL: nil) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        let side = min(raw.size.width, raw.size.height)
        let crop = NSRect(x: (raw.size.width - side) / 2, y: (raw.size.height - side) / 2, width: side, height: side)
        raw.draw(in: NSRect(origin: .zero, size: target), from: crop, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let scaled = NSImage(size: target)
        scaled.addRepresentation(rep)
        let png = rep.representation(using: .png, properties: [:])
        let dataURL = png.map { "data:image/png;base64," + $0.base64EncodedString() }
        return CachedUserAvatar(image: scaled, dataURL: dataURL)
    }
}

/// Circular avatar for a comment author: system picture for the current user, brand icon for known Agents,
/// else uppercased initial on accent (me) or agent purple.
struct CommentAvatarView: View {
    let author: String
    let me: String
    var size: CGFloat = 24

    var body: some View {
        let isMe = author == me
        if isMe, let image = CommentAvatars.userImage {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
                .accessibilityHidden(true)
        } else {
            let brand = isMe ? CommentAvatars.Brand.other : CommentAvatars.Brand.match(author)
            ZStack {
                Circle().fill(isMe ? AnyShapeStyle(.tint) : AnyShapeStyle(brand.color))
                if !isMe, let symbol = brand.symbolName {
                    Image(systemName: symbol)
                        .font(.system(size: size * 0.48, weight: .bold))
                        .foregroundStyle(.white)
                } else {
                    Text(String(author.prefix(1)).uppercased())
                        .font(.system(size: size * 0.46, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        }
    }
}
