import Foundation

/// A git worktree a file is in (docs/editing-spec.md §6.2): its folder, a short name to tell it from the main
/// checkout (`worktrees/fix-ui`), and its branch.
nonisolated struct Worktree: Equatable {
    let root: URL
    let name: String
    let branch: String?

    /// Nil in a main checkout (".git" is a folder) or outside git: only a linked worktree has ".git" as a file.
    static func of(_ url: URL) -> Worktree? {
        guard let root = GitHistory.repository(for: url) else { return nil }
        let dotGit = root.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit.path, isDirectory: &isDir), !isDir.boolValue,
              let pointer = try? String(contentsOf: dotGit, encoding: .utf8) else { return nil }
        let parent = root.deletingLastPathComponent().lastPathComponent
        return Worktree(root: root, name: parent.isEmpty ? root.lastPathComponent : parent + "/" + root.lastPathComponent,
                        branch: branch(pointer: pointer, root: root))
    }

    /// "gitdir: …" in the worktree's .git file leads to its HEAD: "ref: refs/heads/<branch>".
    private static func branch(pointer: String, root: URL) -> String? {
        guard let line = pointer.split(separator: "\n").first(where: { $0.hasPrefix("gitdir:") }) else { return nil }
        let path = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        let gitDir = path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path)
        guard let head = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8) else { return nil }
        let ref = head.trimmingCharacters(in: .whitespacesAndNewlines)
        if ref.hasPrefix("ref: refs/heads/") { return String(ref.dropFirst("ref: refs/heads/".count)) }
        return ref.isEmpty ? nil : String(ref.prefix(7))
    }
}
