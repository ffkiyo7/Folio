import Foundation

/// 打开路径… and ⌘P with a path (docs/editing-spec.md §6.2): an absolute path, `~/…`, or one relative to the
/// window's folder, completed from what is on disk. Hidden files are offered once the name typed starts with ".".
nonisolated enum PathCompletion {
    struct Candidate: Equatable {
        let url: URL
        let isFolder: Bool
        /// What the field shows after Tab: the path as the user writes it, folders ending in "/".
        let text: String
    }

    /// ⌘P takes these as a path rather than a name to look for.
    static func looksLikePath(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.hasPrefix("/") || q.hasPrefix("~")
    }

    /// The file or folder `query` names; nil for an empty one.
    static func resolve(_ query: String, root: URL?) -> URL? {
        var q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.count > 1, (q.hasPrefix("'") && q.hasSuffix("'")) || (q.hasPrefix("\"") && q.hasSuffix("\"")) {
            q = String(q.dropFirst().dropLast())
        }
        guard !q.isEmpty else { return nil }
        if q.hasPrefix("file://"), let url = URL(string: q), url.isFileURL { return url.standardizedFileURL }
        let expanded = (q as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded).standardizedFileURL }
        guard let root else { return nil }
        return root.appendingPathComponent(expanded).standardizedFileURL
    }

    /// Entries of the folder the query is in whose names start with what follows its last "/", folders first.
    static func candidates(_ query: String, root: URL?, limit: Int = 12) -> [Candidate] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let slash = q.lastIndex(of: "/")
        let folderPart = slash.map { String(q[...$0]) } ?? (q == "~" ? "~/" : "")
        let prefix = slash.map { String(q[q.index(after: $0)...]) } ?? (q == "~" ? "" : q)
        guard let folder = folderPart.isEmpty ? root : resolve(folderPart, root: root) else { return [] }
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return [] }
        let showHidden = prefix.hasPrefix(".")
        var out: [Candidate] = []
        for name in names {
            guard showHidden || !name.hasPrefix("."), name.lowercased().hasPrefix(prefix.lowercased()) else { continue }
            let url = folder.appendingPathComponent(name)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            out.append(Candidate(url: url.standardizedFileURL, isFolder: isDir.boolValue,
                                 text: folderPart + name + (isDir.boolValue ? "/" : "")))
        }
        out.sort { a, b in
            a.isFolder != b.isFolder ? a.isFolder : a.url.lastPathComponent.localizedStandardCompare(b.url.lastPathComponent) == .orderedAscending
        }
        return Array(out.prefix(limit))
    }
}
