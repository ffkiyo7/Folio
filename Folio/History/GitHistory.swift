import Foundation

/// A file's history from git (`git log --follow`, `git show`), for the timeline. Runs git synchronously: call it
/// off the main thread.
nonisolated enum GitHistory {
    struct Commit: Equatable, Sendable {
        let hash: String
        let short: String
        let date: Date
        let subject: String
        /// The file's path at that commit, from the repository's root (it may have been renamed since).
        let path: String
        let added: Int?
        let removed: Int?
    }

    static let limit = 100

    /// The work tree the file is in.
    static func repository(for url: URL) -> URL? {
        var dir = url.deletingLastPathComponent().standardizedFileURL
        let fm = FileManager.default
        while true {
            if fm.fileExists(atPath: dir.appendingPathComponent(".git").path) { return dir }
            // The root is caught by its path: for a URL bridged from NSURL (what AppKit hands over), the parent of
            // "/" is "/..", then "/../..", never "/" again, and comparing parent with child loops forever.
            if dir.path == "/" || dir.path.isEmpty { return nil }
            dir = dir.deletingLastPathComponent().standardizedFileURL
        }
    }

    /// The commits that touched the file, newest first; nil when it isn't in a repository or git has no history
    /// for it (an untracked file).
    static func commits(for url: URL, limit: Int = limit) -> (repository: URL, commits: [Commit])? {
        guard let repo = repository(for: url),
              let relative = relativePath(of: url, in: repo),
              let out = git(["log", "--follow", "--numstat", "-n", String(limit),
                             "--format=%x1e%H%x1f%h%x1f%ct%x1f%s", "--", relative], in: repo)
        else { return nil }
        let commits = parseLog(out, path: relative)
        return commits.isEmpty ? nil : (repo, commits)
    }

    /// The file's text at a commit.
    static func content(of commit: Commit, in repository: URL) -> String? {
        git(["show", "\(commit.hash):\(commit.path)"], in: repository)
    }

    /// The file as of the last commit, for the editor's change marks; nil outside git or for an untracked file.
    static func headContent(for url: URL) -> String? {
        guard let repo = repository(for: url), let relative = relativePath(of: url, in: repo) else { return nil }
        return git(["show", "HEAD:./" + relative], in: repo)
    }

    static func relativePath(of url: URL, in repository: URL) -> String? {
        // Both resolved, so /var and /private/var (or other links) don't make the file look outside the repository.
        let file = url.resolvingSymlinksInPath().standardizedFileURL.path
        let root = repository.resolvingSymlinksInPath().standardizedFileURL.path
        guard file.hasPrefix(root + "/") else { return nil }
        return String(file.dropFirst(root.count + 1))
    }

    /// `git log --numstat` output with records starting with U+001E. `path` is the file's current path; renames
    /// on the way back are followed through the numstat lines.
    static func parseLog(_ out: String, path: String) -> [Commit] {
        var commits: [Commit] = []
        for record in out.split(separator: "\u{1e}") {
            let lines = record.split(separator: "\n", omittingEmptySubsequences: true)
            guard let header = lines.first else { continue }
            let fields = header.split(separator: "\u{1f}", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 4, let seconds = TimeInterval(fields[2]) else { continue }
            var added: Int?, removed: Int?
            var atCommit = commits.last?.path ?? path
            if let stat = lines.dropFirst().first {
                let parts = stat.split(separator: "\t", maxSplits: 2).map(String.init)
                if parts.count == 3 {
                    added = Int(parts[0])
                    removed = Int(parts[1])
                    atCommit = renamedPath(parts[2])
                }
            }
            commits.append(Commit(hash: fields[0], short: fields[1], date: Date(timeIntervalSince1970: seconds),
                                  subject: fields[3], path: atCommit, added: added, removed: removed))
        }
        return commits
    }

    /// The path after a rename in numstat's notation: "a.md => b.md", "docs/{a.md => b.md}".
    static func renamedPath(_ field: String) -> String {
        guard field.contains(" => ") else { return field }
        if let open = field.firstIndex(of: "{"), let close = field.firstIndex(of: "}"), open < close {
            let prefix = field[..<open]
            let suffix = field[field.index(after: close)...]
            let inside = field[field.index(after: open)..<close]
            let newPart = inside.components(separatedBy: " => ").last ?? ""
            return (prefix + newPart + suffix).replacingOccurrences(of: "//", with: "/")
        }
        return field.components(separatedBy: " => ").last ?? field
    }

    private static func git(_ arguments: [String], in directory: URL) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", directory.path, "-c", "core.quotepath=off"] + arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
