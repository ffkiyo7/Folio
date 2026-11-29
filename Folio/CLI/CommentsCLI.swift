import Foundation

/// `folio comments …` (docs/editing-spec.md §5.2), for agents that would rather run a command than edit a comment
/// block by hand. The app's own executable runs it (`Folio --cli comments …`, see FolioMain) without starting the
/// app; it reads and writes with the same KaniFormat and SafeWriter as the app.
enum CommentsCLI {
    struct Output: Equatable {
        var out = ""
        var err = ""
    }

    static let usage = """
    用法：
      folio comments list [文件或目录…] [--open | --all] [--json]
      folio comments start <文件> [id] [--as 名字] [--pid <pid>]
      folio comments stop  <文件> [id] [--as 名字]
      folio comments reply <文件> <id> "内容" [--as 名字]
      folio comments resolve <文件> <id> ["说明"] [--as 名字]

    list     列出评论：文件:行号 #id 状态 “引文” 最后一条消息。默认只列 open 的，--all 也列 done 的。
    start    标记正在处理某条评论或整篇文档（仅写入本地缓存，不改动 Markdown 文件）。
    stop     结束处理中状态；省略 id 时清除该署名在此文件下的全部条目。
    reply    在评论里回复一条（顺手清除该条评论的处理中状态）。
    resolve  把评论标成 done（作者在 Folio 里确认后移出文件），可以顺带回复一句说明。
    --as     署名，默认取环境变量 FOLIO_AUTHOR，再没有就是 agent。
    --pid    可选，显式传入长生命周期进程 PID 时才启用探活，默认不写 PID。
    """

    /// `args` are what follows `--cli comments`. Returns the exit status: 0, 1 for a failure, 2 for wrong usage.
    static func run(_ args: [String], cwd: URL, environment: [String: String] = ProcessInfo.processInfo.environment,
                    activityRoot: URL = CommentActivityStore.defaultRoot, output: inout Output) -> Int32 {
        var rest = args
        guard !rest.isEmpty else {
            output.err += usage + "\n"
            return 2
        }
        let command = rest.removeFirst()
        var flags: Set<String> = []
        var author = environment["FOLIO_AUTHOR"].flatMap { clean($0) } ?? "agent"
        var pid: Int32?
        var positional: [String] = []
        var i = 0
        while i < rest.count {
            let a = rest[i]
            if a == "--as" {
                guard i + 1 < rest.count, let name = clean(rest[i + 1]) else {
                    output.err += "folio comments: --as 后面要跟署名\n"
                    return 2
                }
                author = name
                i += 2
                continue
            }
            if a == "--pid" {
                guard i + 1 < rest.count, let parsed = Int32(rest[i + 1]), parsed > 0 else {
                    output.err += "folio comments: --pid 后面要跟正整数 PID\n"
                    return 2
                }
                pid = parsed
                i += 2
                continue
            }
            if a.hasPrefix("--") && a.count > 2 { flags.insert(a) } else { positional.append(a) }
            i += 1
        }
        switch command {
        case "list":
            guard pid == nil else { return wrong("list 不支持 --pid", &output) }
            let unknown = flags.subtracting(["--open", "--all", "--json"])
            guard unknown.isEmpty else { return wrong("不认识的选项 \(unknown.sorted().joined(separator: " "))", &output) }
            return list(positional.isEmpty ? ["."] : positional, all: flags.contains("--all"), json: flags.contains("--json"),
                        cwd: cwd, output: &output)
        case "start":
            guard flags.isEmpty, positional.count == 1 || positional.count == 2 else {
                return wrong("start 需要 <文件> [id]", &output)
            }
            return startWorking(positional[0], id: positional.count == 2 ? positional[1] : nil,
                                author: author, pid: pid, cwd: cwd, activityRoot: activityRoot, output: &output)
        case "stop":
            guard flags.isEmpty, pid == nil, positional.count == 1 || positional.count == 2 else {
                return wrong("stop 需要 <文件> [id]", &output)
            }
            return stopWorking(positional[0], id: positional.count == 2 ? positional[1] : nil,
                               author: author, cwd: cwd, activityRoot: activityRoot, output: &output)
        case "reply":
            guard flags.isEmpty, pid == nil, positional.count == 3 else { return wrong("reply 需要 <文件> <id> \"内容\"", &output) }
            let text = positional[2].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return wrong("回复内容是空的", &output) }
            return change(positional[0], id: positional[1], cwd: cwd, activityRoot: activityRoot, output: &output, done: "已回复") { t in
                var t = t
                t.messages.append(.init(author: author, date: KaniFormat.timestamp(), text: text))
                return t
            }
        case "resolve":
            guard flags.isEmpty, pid == nil, positional.count == 2 || positional.count == 3 else {
                return wrong("resolve 需要 <文件> <id>", &output)
            }
            let note = positional.count == 3 ? positional[2].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            return change(positional[0], id: positional[1], cwd: cwd, activityRoot: activityRoot, output: &output, done: "已标成 done") { t in
                var t = t
                t.status = .done
                if !note.isEmpty { t.messages.append(.init(author: author, date: KaniFormat.timestamp(), text: note)) }
                return t
            }
        case "help", "--help", "-h":
            output.out += usage + "\n"
            return 0
        default:
            return wrong("没有 \(command) 这个子命令", &output)
        }
    }

    private static func wrong(_ message: String, _ output: inout Output) -> Int32 {
        output.err += "folio comments: \(message)\n\n\(usage)\n"
        return 2
    }

    /// A name that fits the `@<作者>:` syntax: no spaces or colons.
    private static func clean(_ name: String) -> String? {
        let s = name.filter { !$0.isWhitespace && $0 != ":" && $0 != "@" }
        return s.isEmpty ? nil : s
    }

    // MARK: list

    private static func list(_ paths: [String], all: Bool, json: Bool, cwd: URL, output: inout Output) -> Int32 {
        var status: Int32 = 0
        var files: [URL] = []
        for p in paths {
            let url = resolve(p, cwd: cwd)
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else {
                output.err += "folio comments: \(p): 没有这个文件或目录\n"
                status = 1
                continue
            }
            if isFolder.boolValue {
                files += FileIndex.files(in: url, limit: 100_000).map(\.url).filter { FileKind(url: $0).isMarkdown }
            } else {
                files.append(url.standardizedFileURL)
            }
        }
        var seen: Set<String> = []
        files = files.filter { seen.insert($0.path).inserted }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }

        var rows: [[String: Any]] = []
        for url in files {
            guard let text = read(url)?.text else { continue }
            let parsed = KaniFormat.parse(TextFormat.normalize(text))
            let name = display(url, cwd: cwd)
            for line in parsed.broken {
                output.err += "\(name):\(line + 1) 评论块没有结束（缺少 -->）\n"
            }
            for t in parsed.threads where all || t.status == .open {
                if json {
                    rows.append(row(t, file: name, path: url.path))
                } else {
                    var parts = ["\(name):\(t.lines.lowerBound + 1)", "#\(shownID(t))", t.status.rawValue]
                    if let q = t.quote { parts.append("“\(q)”") }
                    if let m = t.messages.last {
                        parts.append("\(m.author): \(m.text.replacingOccurrences(of: "\n", with: " ⏎ "))")
                    }
                    output.out += parts.joined(separator: " ") + "\n"
                }
            }
        }
        if json, let data = try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            output.out += String(decoding: data, as: UTF8.self) + "\n"
        }
        return status
    }

    /// A block without an id of its own (`<!-- kani: …`, or `<!-- kani` with no header) is shown, and taken, as
    /// "~" and its line number as listed (from 1).
    private static func shownID(_ t: KaniThread) -> String { t.id.hasPrefix("~") ? "~\(t.lines.lowerBound + 1)" : t.id }

    private static func internalID(_ id: String) -> String {
        guard id.hasPrefix("~"), let n = Int(id.dropFirst()) else { return id }
        return "~\(n - 1)"
    }

    /// How far a block without an id may have moved from the line it was listed at (a reply written just above).
    static let shortDrift = 2

    /// A block without an id is found at its line, else at the only such block a line or two from it; nil when
    /// there is none, or more than one, so a stale "~N" never changes a comment it wasn't about.
    private static func shortMatch(_ id: String, in text: String) -> String? {
        guard id.hasPrefix("~"), let line = Int(id.dropFirst()) else { return id }
        let shorts = KaniFormat.parse(text).threads.filter { $0.id.hasPrefix("~") }
        if shorts.contains(where: { $0.id == id }) { return id }
        let near = shorts.filter { abs($0.lines.lowerBound - line) <= shortDrift }
        return near.count == 1 ? near[0].id : nil
    }

    private static func row(_ t: KaniThread, file: String, path: String) -> [String: Any] {
        let messages: [[String: Any]] = t.messages.map { m in
            ["author": m.author, "date": m.date ?? "", "text": m.text]
        }
        var row: [String: Any] = ["file": file, "path": path, "line": t.lines.lowerBound + 1, "id": shownID(t)]
        row["status"] = t.status.rawValue
        row["quote"] = t.quote ?? ""
        row["messages"] = messages
        return row
    }

    // MARK: start, stop

    private static func startWorking(_ path: String, id: String?, author: String, pid: Int32?,
                                     cwd: URL, activityRoot: URL, output: inout Output) -> Int32 {
        let url = resolve(path, cwd: cwd)
        guard FileManager.default.fileExists(atPath: url.path) else {
            output.err += "folio comments: \(path): 没有这个文件\n"
            return 1
        }
        guard let entry = CommentActivityStore.start(file: url, agent: author, threadId: id, pid: pid, root: activityRoot) else {
            output.err += "folio comments: 写不了处理中状态\n"
            return 1
        }
        let target = entry.threadId.map { "#\($0)" } ?? "整篇文档"
        output.out += "已标记 \(author) 正在处理 \(target)\n"
        return 0
    }

    private static func stopWorking(_ path: String, id: String?, author: String,
                                    cwd: URL, activityRoot: URL, output: inout Output) -> Int32 {
        let url = resolve(path, cwd: cwd)
        CommentActivityStore.stop(file: url, agent: author, threadId: id, root: activityRoot)
        let target = id.flatMap { CommentActivityStore.normalizedThreadID($0).map { "#\($0)" } } ?? "全部条目"
        output.out += "已清除 \(author) 的处理中状态（\(target)）\n"
        return 0
    }

    // MARK: reply, resolve

    private static func change(_ path: String, id: String, cwd: URL, activityRoot: URL, output: inout Output, done: String,
                               _ edit: (KaniThread) -> KaniThread) -> Int32 {
        let url = resolve(path, cwd: cwd)
        let id = internalID(id.hasPrefix("#") ? String(id.dropFirst()) : id)
        for _ in 0..<3 {
            guard let loaded = read(url) else {
                output.err += "folio comments: \(path): 读不了这个文件\n"
                return 1
            }
            let base = TextFormat.normalize(loaded.text)
            guard let id = shortMatch(id, in: base) else {
                output.err += "folio comments: \(path) 里第 \(Int(id.dropFirst()).map { $0 + 1 } ?? 0) 行附近没有找到那条没有 id 的评论，先重新 list\n"
                return 1
            }
            var newID = id
            guard let new = KaniFormat.changing(id, in: base, { t in
                let full = KaniFormat.full(t, taken: KaniFormat.ids(base))
                newID = full.id
                return edit(full)
            }) else {
                output.err += "folio comments: \(path) 里没有 #\(id) 这条评论\n"
                return 1
            }
            do {
                switch try SafeWriter.save(new, format: TextFormat(loaded), to: url, baseHash: textHash(base)) {
                case .saved:
                    // Clean up the thread-level working marker (never doc-level, since other open threads may remain).
                    CommentActivityStore.clearThread(file: url, threadId: newID, root: activityRoot)
                    if id != newID { CommentActivityStore.clearThread(file: url, threadId: id, root: activityRoot) }
                    output.out += "\(done) #\(newID)" + (id.hasPrefix("~") ? "（简写的评论改成了完整格式）" : "") + "\n"
                    return 0
                case .changedOnDisk:
                    continue
                }
            } catch {
                output.err += "folio comments: \(path): \(error.message)\n"
                return 1
            }
        }
        output.err += "folio comments: \(path) 一直在被改写，稍后再试\n"
        return 1
    }

    // MARK: Files

    private static func resolve(_ path: String, cwd: URL) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        return (expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : cwd.appendingPathComponent(expanded)).standardizedFileURL
    }

    private static func read(_ url: URL) -> LoadedText? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return TextLoader.decode(data, forceText: true)
    }

    /// Relative to where the command ran when the file is under it.
    private static func display(_ url: URL, cwd: URL) -> String {
        let base = cwd.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }
}
