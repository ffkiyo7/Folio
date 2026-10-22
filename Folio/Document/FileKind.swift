import Foundation
import UniformTypeIdentifiers

/// How a file is shown. Decided from its name only; the content decides empty / binary later.
nonisolated enum FileKind: Equatable, Sendable {
    case markdown
    /// `language` is a highlight.js language name; `label` is shown after the path.
    case code(language: String?, label: String)
    case log
    case text

    init(url: URL) {
        let name = url.lastPathComponent
        let lower = name.lowercased()
        let ext = url.pathExtension.lowercased()

        if let byName = Self.names[lower] {
            self = .code(language: byName.0, label: byName.1)
        } else if Self.markdownExtensions.contains(ext) {
            self = .markdown
        } else if ext == "log" || lower.contains(".log.") {
            self = .log
        } else if let code = Self.code[ext] {
            self = .code(language: code.0, label: code.1)
        } else {
            self = .text
        }
    }

    var isMarkdown: Bool { self == .markdown }

    /// Files the sidebar lists: anything with a known text type, plus files without an extension (LICENSE, Makefile).
    static func isOpenable(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext.isEmpty { return true }
        if markdownExtensions.contains(ext) || code[ext] != nil || ext == "log" || plain.contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .text)
    }

    /// Extensions per family, for the default-app setup.
    static var markdownFileExtensions: Set<String> { markdownExtensions }
    static var plainFileExtensions: Set<String> { plain.union(["log"]) }
    static var codeFileExtensions: Set<String> { Set(code.keys) }

    private static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "mdx"]
    private static let plain: Set<String> = ["txt", "text", "nfo", "asc", "srt", "vtt"]

    private static let names: [String: (String?, String)] = [
        "makefile": ("makefile", "Makefile"),
        "gnumakefile": ("makefile", "Makefile"),
        "dockerfile": ("dockerfile", "Dockerfile"),
        "containerfile": ("dockerfile", "Dockerfile"),
        "cmakelists.txt": ("cmake", "CMake"),
        "gemfile": ("ruby", "Ruby"),
        "rakefile": ("ruby", "Ruby"),
        "podfile": ("ruby", "Ruby"),
        "brewfile": ("ruby", "Ruby"),
        "package.resolved": ("json", "JSON"),
        ".gitignore": ("bash", "Git"),
        ".gitattributes": ("bash", "Git"),
        ".env": ("bash", "Env"),
        ".zshrc": ("bash", "Shell"),
        ".bashrc": ("bash", "Shell"),
        ".bash_profile": ("bash", "Shell"),
        ".zprofile": ("bash", "Shell"),
        ".editorconfig": ("ini", "EditorConfig")
    ]

    private static let code: [String: (String?, String)] = [
        "json": ("json", "JSON"), "jsonc": ("json", "JSON"), "json5": ("json", "JSON"), "jsonl": ("json", "JSON Lines"),
        "geojson": ("json", "GeoJSON"), "ipynb": ("json", "Jupyter"),
        "yaml": ("yaml", "YAML"), "yml": ("yaml", "YAML"),
        "toml": ("ini", "TOML"), "ini": ("ini", "INI"), "cfg": ("ini", "INI"), "conf": ("ini", "Config"),
        "properties": ("properties", "Properties"), "env": ("bash", "Env"),
        "xml": ("xml", "XML"), "plist": ("xml", "Property List"), "svg": ("xml", "SVG"), "xib": ("xml", "XML"),
        "storyboard": ("xml", "XML"), "entitlements": ("xml", "Property List"),
        "html": ("xml", "HTML"), "htm": ("xml", "HTML"), "xhtml": ("xml", "HTML"), "vue": ("xml", "Vue"),
        "css": ("css", "CSS"), "scss": ("scss", "SCSS"), "sass": ("scss", "Sass"), "less": ("less", "Less"),
        "js": ("javascript", "JavaScript"), "mjs": ("javascript", "JavaScript"), "cjs": ("javascript", "JavaScript"),
        "jsx": ("javascript", "JSX"), "ts": ("typescript", "TypeScript"), "tsx": ("typescript", "TSX"),
        "mts": ("typescript", "TypeScript"), "cts": ("typescript", "TypeScript"),
        "swift": ("swift", "Swift"), "m": ("objectivec", "Objective-C"), "mm": ("objectivec", "Objective-C++"),
        "h": ("c", "C Header"), "c": ("c", "C"), "cc": ("cpp", "C++"), "cpp": ("cpp", "C++"), "cxx": ("cpp", "C++"),
        "hpp": ("cpp", "C++ Header"), "hh": ("cpp", "C++ Header"),
        "cs": ("csharp", "C#"), "java": ("java", "Java"), "kt": ("kotlin", "Kotlin"), "kts": ("kotlin", "Kotlin"),
        "scala": ("scala", "Scala"), "groovy": ("groovy", "Groovy"), "gradle": ("groovy", "Gradle"),
        "go": ("go", "Go"), "rs": ("rust", "Rust"), "zig": (nil, "Zig"), "dart": ("dart", "Dart"),
        "py": ("python", "Python"), "pyi": ("python", "Python"), "rb": ("ruby", "Ruby"), "php": ("php", "PHP"),
        "pl": ("perl", "Perl"), "pm": ("perl", "Perl"), "lua": ("lua", "Lua"), "r": ("r", "R"),
        "jl": ("julia", "Julia"), "ex": ("elixir", "Elixir"), "exs": ("elixir", "Elixir"), "erl": ("erlang", "Erlang"),
        "hs": ("haskell", "Haskell"), "clj": ("clojure", "Clojure"), "ml": ("ocaml", "OCaml"), "fs": ("fsharp", "F#"),
        "sh": ("bash", "Shell"), "bash": ("bash", "Shell"), "zsh": ("bash", "Shell"), "fish": ("bash", "Fish"),
        "command": ("bash", "Shell"), "ps1": ("powershell", "PowerShell"), "bat": ("dos", "Batch"), "cmd": ("dos", "Batch"),
        "sql": ("sql", "SQL"), "graphql": ("graphql", "GraphQL"), "gql": ("graphql", "GraphQL"),
        "proto": ("protobuf", "Protobuf"), "tex": ("latex", "LaTeX"), "bib": ("latex", "BibTeX"),
        "diff": ("diff", "Diff"), "patch": ("diff", "Diff"), "cmake": ("cmake", "CMake"), "mk": ("makefile", "Makefile"),
        "vim": ("vim", "Vim Script"), "nginx": ("nginx", "Nginx"), "dockerfile": ("dockerfile", "Dockerfile"),
        "tf": ("ini", "Terraform"), "hcl": ("ini", "HCL"), "nix": ("nix", "Nix"),
        "csv": (nil, "CSV"), "tsv": (nil, "TSV"), "lock": (nil, "Lockfile"), "resolved": ("json", "JSON"),
        "gitignore": ("bash", "Git"), "strings": (nil, "Strings"), "xcstrings": ("json", "String Catalog"),
        "pbxproj": (nil, "Xcode Project"), "xcconfig": ("ini", "Xcode Config")
    ]
}
