import AppKit

/// 在仓库里添加评论约定… (docs/editing-spec.md §5.2): a paragraph in the repository's AGENTS.md that tells agents
/// how to read and answer kani comments. Shown first; written only after 添加.
enum CommentConvention {
    static let heading = "## 文档里的评论（kani）"

    static let text = """
    \(heading)

    Markdown 文件里的 `<!-- kani #<id> open … -->` 是评论，用 Folio 写的。处理方法：

    - 回复：在评论块的 `-->` 前加一行 `@<你的名字>: <内容>`；多段内容的续行不要以 `@`、`>` 开头，内容里的 `-->` 写成 `--\\>`。
    - 改完评论说的内容后，把第一行的 `open` 改成 `done`，由作者在 Folio 里确认。
    - 不要删除评论块，也不要改别人写的行；提交时评论块可以一起提交。
    - 新建评论用同样的格式，放在被评论的块后面、前后各空一行；id 是 4 位小写字母或数字，同一个文件里不重复。
    - 也可以用命令行：`folio comments list`、`folio comments start <文件> [id] --as <名字>`、`folio comments stop <文件> [id] --as <名字>`、`folio comments reply <文件> <id> "内容" --as <名字>`、`folio comments resolve <文件> <id>`。
    """

    static let conventionFiles = ["AGENTS.md", "CLAUDE.md"]

    /// Where the paragraph goes: AGENTS.md at the root of the file's repository or worktree, else beside the file.
    static func target(for file: URL) -> URL {
        let root = GitHistory.repository(for: file) ?? file.deletingLastPathComponent()
        return root.appendingPathComponent("AGENTS.md")
    }

    /// Returns the name of the first convention file (`AGENTS.md` or `CLAUDE.md`) in the repository/worktree root
    /// (or file's folder when not in git) that already contains the kani comment convention; nil if none matches.
    static func detect(for file: URL) -> String? {
        let root = GitHistory.repository(for: file) ?? file.deletingLastPathComponent()
        for name in conventionFiles {
            let url = root.appendingPathComponent(name)
            if let content = try? String(contentsOf: url, encoding: .utf8), hasConvention(content) {
                return name
            }
        }
        return nil
    }

    static func hasConvention(_ content: String) -> Bool {
        content.contains(heading) || content.contains("<!-- kani #<id>")
    }

    /// `existing` with the paragraph at the end; nil when it already has it.
    static func appended(to existing: String?) -> String? {
        guard let existing, !existing.isEmpty else { return text + "\n" }
        if hasConvention(existing) { return nil }
        let body = existing.hasSuffix("\n") ? existing : existing + "\n"
        return body + "\n" + text + "\n"
    }

    /// The menu item: the paragraph and where it goes, then 添加.
    static func offer(for file: URL, in window: NSWindow?) {
        let url = target(for: file)
        let existing = try? String(contentsOf: url, encoding: .utf8)
        let alert = NSAlert()
        guard let new = appended(to: existing) else {
            alert.messageText = "这个仓库的 AGENTS.md 里已经有评论约定了"
            alert.informativeText = url.path
            run(alert, in: window) { _ in }
            return
        }
        alert.messageText = existing == nil ? "新建 AGENTS.md 并写入评论约定？" : "在 AGENTS.md 末尾加上评论约定？"
        alert.informativeText = (url.path as NSString).abbreviatingWithTildeInPath
        alert.accessoryView = preview(text)
        alert.addButton(withTitle: existing == nil ? "新建" : "添加")
        alert.addButton(withTitle: "取消")
        run(alert, in: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            do {
                try new.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                let failed = NSAlert(error: error)
                failed.messageText = "没有写进 AGENTS.md"
                run(failed, in: window) { _ in }
            }
        }
    }

    private static func preview(_ text: String) -> NSView {
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 460, height: 190)
        scroll.borderType = .bezelBorder
        if let view = scroll.documentView as? NSTextView {
            view.string = text
            view.isEditable = false
            view.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            view.textContainerInset = NSSize(width: 6, height: 6)
        }
        return scroll
    }

    private static func run(_ alert: NSAlert, in window: NSWindow?, _ done: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window {
            alert.beginSheetModal(for: window) { response in MainActor.assumeIsolated { done(response) } }
        } else {
            done(alert.runModal())
        }
    }
}
