import Foundation

/// A file somewhere under the folder ⌘P and ⇧⌘F search.
struct IndexedFile: Hashable, Sendable {
    let url: URL
    /// From that folder, "docs/guide.md".
    let relativePath: String
    let modified: Date
    var name: String { url.lastPathComponent }
}

/// Every openable file under a folder, subfolders included, newest change first: what ⌘P and ⇧⌘F search (the
/// sidebar stays flat). In a git work tree it is what git lists, so .gitignore applies; elsewhere a walk that
/// skips hidden folders and dependency or build output. Capped, so a huge folder stays quick.
nonisolated enum FileIndex {
    static let limit = 5000
    /// Folders a walk never enters, wherever they are.
    private static let skippedNames: Set<String> = [
        "node_modules", "bower_components", "Pods", "Carthage", "DerivedData", "build", "dist", "target",
        "__pycache__", "venv"
    ]
    private static let maxVisited = 50_000

    static func files(in root: URL, limit: Int = limit) -> [IndexedFile] {
        let root = root.standardizedFileURL
        // Dates are looked up only for candidates, so the cap on those keeps a huge repository quick too.
        let paths = (gitFiles(in: root) ?? walk(root)).lazy
            .filter { path in !path.split(separator: "/").contains { $0.hasPrefix(".") } }
            .filter { FileKind.isOpenable(URL(fileURLWithPath: $0)) }
            .prefix(limit * 4)
        var files: [IndexedFile] = []
        for path in paths {
            let url = root.appendingPathComponent(path)
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  values.isRegularFile == true else { continue }
            files.append(IndexedFile(url: url.standardizedFileURL, relativePath: path,
                                     modified: values.contentModificationDate ?? .distantPast))
        }
        files.sort {
            $0.modified != $1.modified ? $0.modified > $1.modified
                : $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
        }
        return Array(files.prefix(limit))
    }

    /// Tracked and untracked files that are not ignored, relative to `root`; nil outside a git work tree.
    private static func gitFiles(in root: URL) -> [String]? {
        guard isInGitWorkTree(root) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", root.path, "ls-files", "-z", "--cached", "--others", "--exclude-standard"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        var seen = Set<String>()
        // A file with merge conflicts is listed once per stage.
        return data.split(separator: 0).compactMap { String(data: Data($0), encoding: .utf8) }.filter { seen.insert($0).inserted }
    }

    /// Looks for `.git` here and above, so git only runs where it has something to say.
    private static func isInGitWorkTree(_ root: URL) -> Bool {
        var path = root.path
        while true {
            if FileManager.default.fileExists(atPath: (path as NSString).appendingPathComponent(".git")) { return true }
            if path == "/" || path.isEmpty { return false }
            path = (path as NSString).deletingLastPathComponent
        }
    }

    private static func walk(_ root: URL) -> [String] {
        let keys: [URLResourceKey] = [.isDirectoryKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let protected = protectedFolders(under: root)
        var paths: [String] = []
        var visited = 0
        for case let url as URL in walker {
            visited += 1
            if visited > maxVisited || paths.count >= limit * 4 { break }
            if (try? url.resourceValues(forKeys: Set(keys)).isDirectory) == true {
                if skippedNames.contains(url.lastPathComponent) || protected.contains(url.path) { walker.skipDescendants() }
                continue
            }
            // Built from the components below the root, whatever form the enumerator gives the root's path in.
            paths.append(url.pathComponents.suffix(walker.level).joined(separator: "/"))
        }
        return paths
    }

    /// Folders macOS guards with a privacy prompt. A walk that starts at the home folder (or above it) leaves them
    /// alone; one that starts inside them was asked for.
    private static func protectedFolders(under root: URL) -> Set<String> {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        guard root.contains(URL(fileURLWithPath: home)) else { return [] }
        return Set(["Library", "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public"].map { home + "/" + $0 })
    }
}
