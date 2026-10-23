import SwiftUI

/// A private highlight, with an optional note, on a passage of a Markdown or text file (Annotate board). It is
/// kept by its quote, ~32 characters on each side and the source line (tools/web/src/anchor.js), so it finds its
/// text again after the file changes; when the text is gone it is listed as lost until deleted.
nonisolated struct Annotation: Identifiable, Equatable, Sendable {
    enum Color: String, CaseIterable, Identifiable, Sendable {
        case yellow, green, blue, pink
        var id: String { rawValue }
        var label: String {
            switch self {
            case .yellow: "黄色"
            case .green: "绿色"
            case .blue: "蓝色"
            case .pink: "粉色"
            }
        }
        var hex: UInt32 {
            switch self {
            case .yellow: 0xFFD60A
            case .green: 0x34C759
            case .blue: 0x64D2FF
            case .pink: 0xFF6FB5
            }
        }
    }

    let id: String
    /// The file, standardized.
    let path: String
    let quote: String
    let prefix: String
    let suffix: String
    let line: Int
    var color: Color
    var note: String
    let created: Date

    /// For `Folio.setAnnotations`.
    var arguments: [String: Any] {
        ["id": id, "quote": quote, "prefix": prefix, "suffix": suffix, "line": line, "color": color.rawValue]
    }
}

extension Annotation.Color {
    var swiftUIColor: SwiftUI.Color {
        SwiftUI.Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// What the page sends for a new annotation.
nonisolated struct AnnotationDraft: Equatable, Sendable {
    var quote: String
    var prefix: String
    var suffix: String
    var line: Int
    var color: Annotation.Color
    /// Created from 添加笔记: the note field opens.
    var withNote: Bool
}

/// The annotations table (Store v2).
enum AnnotationStore {
    static func list(_ path: String, store: Store = .shared) -> [Annotation] {
        store.query("""
        SELECT id, path, quote, prefix, suffix, line, color, note, created FROM annotations WHERE path = ? ORDER BY created
        """, [.text(path)]).map { row in
            Annotation(id: row[0].text ?? "", path: row[1].text ?? "", quote: row[2].text ?? "", prefix: row[3].text ?? "",
                       suffix: row[4].text ?? "", line: row[5].int ?? 0,
                       color: Annotation.Color(rawValue: row[6].text ?? "") ?? .yellow, note: row[7].text ?? "",
                       created: Date(timeIntervalSince1970: row[8].double ?? 0))
        }
    }

    static func add(_ a: Annotation, store: Store = .shared) {
        store.execute("""
        INSERT INTO annotations (id, path, quote, prefix, suffix, line, color, note, created) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        """, [.text(a.id), .text(a.path), .text(a.quote), .text(a.prefix), .text(a.suffix), .int(a.line),
              .text(a.color.rawValue), .text(a.note), .double(a.created.timeIntervalSince1970)])
    }

    static func update(_ a: Annotation, store: Store = .shared) {
        store.execute("UPDATE annotations SET color = ?, note = ? WHERE id = ?", [.text(a.color.rawValue), .text(a.note), .text(a.id)])
    }

    static func delete(_ id: String, store: Store = .shared) {
        store.execute("DELETE FROM annotations WHERE id = ?", [.text(id)])
    }
}
