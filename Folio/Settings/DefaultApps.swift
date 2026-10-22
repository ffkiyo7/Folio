import AppKit
import Observation
import UniformTypeIdentifiers

/// The three file families Folio can be the default app for, each on its own (Settings board).
enum FileFamily: String, CaseIterable, Identifiable {
    case markdown, text, code

    var id: String { rawValue }

    var label: String {
        switch self {
        case .markdown: "Markdown"
        case .text: "纯文本与日志"
        case .code: "代码与配置"
        }
    }

    var extensionsLabel: String {
        switch self {
        case .markdown: ".md  .markdown"
        case .text: ".txt  .log  .csv"
        case .code: ".json  .yaml  .toml  .swift  .py  .js  .sh 等"
        }
    }

    /// The content types whose default handler is set. Dynamic types (extensions nobody declared) are left out:
    /// they are not shared between apps, so a default for them would not stick.
    nonisolated var types: [UTType] {
        var types: [UTType]
        let extensions: Set<String>
        switch self {
        case .markdown:
            types = [UTType("net.daringfireball.markdown")].compactMap { $0 }
            extensions = FileKind.markdownFileExtensions
        case .text:
            types = [.plainText, .utf8PlainText, .log, .commaSeparatedText, .tabSeparatedText]
            extensions = FileKind.plainFileExtensions
        case .code:
            types = [.sourceCode, .script, .shellScript, .json, .yaml, .xml, .propertyList]
            extensions = FileKind.codeFileExtensions.subtracting(["csv", "tsv", "svg", "html", "htm", "xhtml"])
        }
        for ext in extensions.sorted() {
            if let type = UTType(filenameExtension: ext), !type.isDynamic, !types.contains(type) { types.append(type) }
        }
        return types
    }

    /// The type that decides whether the family reads as "default" in the UI.
    nonisolated var primaryType: UTType {
        switch self {
        case .markdown: UTType("net.daringfireball.markdown") ?? .plainText
        case .text: .plainText
        case .code: .json
        }
    }
}

/// Which families open in Folio, and setting Folio as their default app through Launch Services.
@Observable
final class DefaultApps {
    static let shared = DefaultApps()

    private(set) var defaults: Set<FileFamily> = []

    var isDefaultForAll: Bool { defaults.count == FileFamily.allCases.count }

    init() {
        refresh()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DefaultApps.shared.refresh() }
        }
    }

    func refresh() {
        let ours = Bundle.main.bundleIdentifier
        let found = Set(FileFamily.allCases.filter { family in
            guard let app = NSWorkspace.shared.urlForApplication(toOpen: family.primaryType) else { return false }
            return Bundle(url: app)?.bundleIdentifier == ours
        })
        if found != defaults { defaults = found }
    }

    func makeDefault(_ families: [FileFamily]) {
        let app = Bundle.main.bundleURL
        Task {
            for family in families {
                for type in family.types {
                    try? await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: type)
                }
            }
            refresh()
        }
    }
}
