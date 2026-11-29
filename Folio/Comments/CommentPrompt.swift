import Foundation

/// Builds concise, structured prompts for handing open kani comments to any terminal/local Agent
/// (docs/review-mode-spec.md §2).
enum CommentPrompt {
    static let collapseThreshold = 10

    /// Canonical absolute path with symlinks resolved so worktrees and symlinks never confuse an Agent.
    static func canonicalPath(for url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// Generates the prompt for a document's open comments or one specific thread.
    /// Returns nil when `threads` is empty.
    static func build(fileURL: URL, threads: [KaniThread], single: Bool = false,
                      language: Prefs.CommentPromptLanguage = Prefs.commentPromptLanguage,
                      conventionFile: String? = nil, cliInstalled: Bool? = nil) -> String? {
        let targets = single ? threads : threads.filter { $0.status == .open }
        guard !targets.isEmpty else { return nil }
        let path = canonicalPath(for: fileURL)
        let convention = conventionFile ?? CommentConvention.detect(for: fileURL)
        let hasCLI = cliInstalled ?? CommandLineTool.points(CommandLineTool.defaultLink, to: CommandLineTool.script)
        return build(path: path, threads: targets, single: single || targets.count == 1,
                     language: language, conventionFile: convention, cliInstalled: hasCLI)
    }

    /// Pure builder for direct testing without touching the filesystem or defaults.
    static func build(path: String, threads: [KaniThread], single: Bool,
                      language: Prefs.CommentPromptLanguage, conventionFile: String?,
                      cliInstalled: Bool) -> String? {
        guard !threads.isEmpty else { return nil }
        let isSingle = single && threads.count == 1
        let body: String
        switch language {
        case .zhHans:
            body = buildChinese(path: path, threads: threads, single: isSingle, conventionFile: conventionFile)
        case .en:
            body = buildEnglish(path: path, threads: threads, single: isSingle, conventionFile: conventionFile)
        }
        guard cliInstalled else { return body }
        let cmd = startCommand(path: path, singleThread: isSingle ? threads[0] : nil, language: language)
        switch language {
        case .zhHans:
            return body + "\n开始前可运行 `\(cmd)` 标记处理中。"
        case .en:
            return body + "\nBefore starting, run `\(cmd)` to show working status."
        }
    }

    /// Toast copy shown after copying.
    static func toast(for threads: [KaniThread], single: Bool) -> String {
        if single, let first = threads.first {
            if isShort(first) {
                return "已拷贝第 \(first.lines.lowerBound + 1) 行评论指令"
            }
            return "已拷贝 #\(first.id) 评论指令"
        }
        return "已拷贝 \(threads.count) 条评论指令"
    }

    // MARK: Templates

    private static func isShort(_ t: KaniThread) -> Bool {
        t.short || t.id.hasPrefix("~")
    }

    private static func listItem(_ t: KaniThread, language: Prefs.CommentPromptLanguage) -> String {
        if isShort(t) {
            let line = t.lines.lowerBound + 1
            return language == .zhHans ? "第 \(line) 行" : "line \(line)"
        }
        return "#\(t.id)"
    }

    private static func buildChinese(path: String, threads: [KaniThread], single: Bool, conventionFile: String?) -> String {
        let head: String
        if single, let t = threads.first {
            if isShort(t) {
                head = "处理 \(path) 里第 \(t.lines.lowerBound + 1) 行的 kani 评论"
            } else {
                head = "处理 \(path) 里的 kani 评论 #\(t.id)"
            }
        } else if threads.count > collapseThreshold {
            head = "处理 \(path) 里的全部 \(threads.count) 条 open 的 kani 评论"
        } else {
            let items = threads.map { listItem($0, language: .zhHans) }.joined(separator: "、")
            head = "处理 \(path) 里的 \(threads.count) 条 kani 评论（\(items)）"
        }

        if let conventionFile {
            let tail: String
            if single {
                tail = "，改完后回复并标为 done（约定见 \(conventionFile) 的「文档里的评论（kani）」）。"
            } else if threads.count > collapseThreshold {
                tail = "，改完后逐条回复并标为 done（约定见 \(conventionFile) 的「文档里的评论（kani）」）。"
            } else {
                tail = "，改完后回复对应评论并标为 done（约定见 \(conventionFile) 的「文档里的评论（kani）」）。"
            }
            return head + tail
        }

        return head + "。\n规则：文件中 `<!-- kani #id open ... -->` 是评论块；按评论修改正文后，在 `-->` 前加一行 `@<你的名字>: <回复>`（多行续行不以 `@` 或 `>` 开头，正文含 `-->` 写成 `--\\>`），并把首行 `open` 改为 `done`，不要删除评论块。"
    }

    private static func buildEnglish(path: String, threads: [KaniThread], single: Bool, conventionFile: String?) -> String {
        let head: String
        if single, let t = threads.first {
            if isShort(t) {
                head = "Address the kani comment at line \(t.lines.lowerBound + 1) in \(path)"
            } else {
                head = "Address kani comment #\(t.id) in \(path)"
            }
        } else if threads.count > collapseThreshold {
            head = "Address all \(threads.count) open kani comments in \(path)"
        } else {
            let items = threads.map { listItem($0, language: .en) }.joined(separator: ", ")
            head = "Address the \(threads.count) open kani comments (\(items)) in \(path)"
        }

        if let conventionFile {
            let tail = single
                ? ", then reply and mark it done (see \"文档里的评论（kani）\" in \(conventionFile))."
                : ", then reply to each and mark them done (see \"文档里的评论（kani）\" in \(conventionFile))."
            return head + tail
        }

        return head + ".\nConvention: `<!-- kani #id open ... -->` blocks are comments; after updating the text, append `@<your-name>: <reply>` before `-->` (don't start continuation lines with `@` or `>`, escape `-->` as `--\\>`) and change `open` to `done` without deleting the block."
    }

    private static func startCommand(path: String, singleThread: KaniThread?, language: Prefs.CommentPromptLanguage) -> String {
        let safePath = needsQuoting(path) ? "'\(path.replacingOccurrences(of: "'", with: "'\\''"))'" : path
        let namePlaceholder = language == .zhHans ? "<你的名字>" : "<your-name>"
        if let t = singleThread, !isShort(t) {
            return "folio comments start \(safePath) \(t.id) --as \(namePlaceholder)"
        }
        return "folio comments start \(safePath) --as \(namePlaceholder)"
    }

    private static func needsQuoting(_ path: String) -> Bool {
        path.contains { $0.isWhitespace || "\"'`$\\()&;|<>?*[]!{}#~=%^".contains($0) }
    }
}
