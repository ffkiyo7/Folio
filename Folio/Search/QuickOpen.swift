import SwiftUI

/// ⌘P: fuzzy jump across the file names and Markdown headings under the window's folder, subfolders included
/// (QuickOpen board). `file#heading` narrows to the headings of matching files. The same panel picks the file
/// for 在分屏中打开… and 与…对比….
@Observable
final class QuickOpen {
    enum Purpose {
        /// In the current pane; ⌥↩ opens it in a new pane instead.
        case open
        case split
        /// Files only: the pick opens beside the current file with the differences marked.
        case compare
        /// 打开路径…: a path typed or pasted, completed with Tab.
        case path

        var prompt: String {
            switch self {
            case .open: "跳转到文件或标题"
            case .split: "在分屏中打开文件或标题"
            case .compare: "选择要和当前文件对比的文件"
            case .path: "打开路径"
            }
        }
    }

    struct Row: Identifiable, Equatable {
        enum Kind { case file, heading, path }
        let id: Int
        let kind: Kind
        let url: URL
        let title: String
        let titleHits: [Int]
        /// File rows: the subfolder the file is in (the folder itself at the top level). Heading rows: the file's
        /// path (hits for `file#…`) and the heading level.
        let subtitle: String
        let subtitleHits: [Int]
        let headingIndex: Int?
        let glyph: String
        /// Path rows: what Tab puts in the field (nil for the row that opens the path as typed).
        var completion: String? = nil
        var isFolder = false
    }

    struct Results {
        var files: [Row] = []
        var headings: [Row] = []
        var scoped = false
        var paths = false
        var all: [Row] { files + headings }
    }

    var query = "" {
        didSet { if query != oldValue { selection = 0 } }
    }
    var selection = 0
    let purpose: Purpose
    private(set) var headings: [URL: [DocHeading]] = [:]
    /// Newest first. The folder's own files until the index of everything under `root` is built.
    private(set) var files: [IndexedFile]
    let folderPath: String
    /// The folder searched, and the one relative paths start from.
    let root: URL?

    /// `root` is the folder searched; it defaults to `folder`, the open file's.
    init(folder: FolderModel?, root: URL? = nil, purpose: Purpose = .open) {
        self.purpose = purpose
        let root = (root ?? folder?.url)?.standardizedFileURL
        self.root = root
        if let folder, folder.url.standardizedFileURL == root {
            files = folder.files.map { IndexedFile(url: $0.url, relativePath: $0.name, modified: $0.modified) }
        } else {
            files = []
        }
        folderPath = root?.abbreviatedPath ?? ""
        guard let root, purpose != .path else { return }
        Task { [weak self] in
            let (files, headings) = await Task.detached(priority: .userInitiated) {
                let files = FileIndex.files(in: root)
                return (files, Self.loadHeadings(files.filter { FileKind(url: $0.url).isMarkdown }.map(\.url)))
            }.value
            self?.files = files
            self?.headings = headings
        }
    }

    private nonisolated static func loadHeadings(_ urls: [URL]) -> [URL: [DocHeading]] {
        var out: [URL: [DocHeading]] = [:]
        for url in urls.prefix(500) {
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 2_000_000,
                  case .text(let loaded) = TextLoader.load(url, forceText: false) else { continue }
            out[url] = HeadingIndex.headings(in: loaded.text)
        }
        return out
    }

    private static let levelNames = ["一级标题", "二级标题", "三级标题", "四级标题", "五级标题", "六级标题"]

    var results: Results {
        var r = Results()
        var nextID = 0
        func id() -> Int { defer { nextID += 1 }; return nextID }

        if purpose == .path || (purpose != .compare && PathCompletion.looksLikePath(query)) {
            r.paths = true
            r.files = pathRows(id)
            return r
        }

        if let hash = query.firstIndex(of: "#"), purpose != .compare {
            r.scoped = true
            let fq = query[..<hash].trimmingCharacters(in: .whitespaces)
            let hq = query[query.index(after: hash)...].trimmingCharacters(in: .whitespaces)
            var found: [(Double, IndexedFile, DocHeading, [Int], [Int])] = []
            for file in files {
                guard let fh = Fuzzy.match(file.name, fq), let heads = headings[file.url] else { continue }
                for h in heads {
                    guard let hh = Fuzzy.match(h.text, hq) else { continue }
                    found.append((Fuzzy.score(hh) + Fuzzy.score(fh) * 0.3, file, h, hh, fh))
                }
            }
            found.sort { $0.0 < $1.0 }
            r.headings = found.prefix(30).map { item in
                headingRow(id(), file: item.1, heading: item.2, hits: item.3, fileHits: item.4)
            }
            return r
        }

        let q = query.trimmingCharacters(in: .whitespaces)
        var fileMatches: [(Double, Int, IndexedFile, [Int])] = []
        var headMatches: [(Double, IndexedFile, DocHeading, [Int])] = []
        for (order, file) in files.enumerated() {
            if let fh = Fuzzy.match(file.name, q) { fileMatches.append((Fuzzy.score(fh), order, file, fh)) }
            guard !q.isEmpty, purpose != .compare, let heads = headings[file.url] else { continue }
            for h in heads {
                if let hh = Fuzzy.match(h.text, q) { headMatches.append((Fuzzy.score(hh) + 2, file, h, hh)) }
            }
        }
        // Ties (and an empty query) keep the folder's newest-first order.
        fileMatches.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        headMatches.sort { $0.0 < $1.0 }
        r.files = fileMatches.prefix(q.isEmpty ? 10 : 8).map { m in
            let ext = m.2.url.pathExtension
            let subfolder = (m.2.relativePath as NSString).deletingLastPathComponent
            return Row(id: id(), kind: .file, url: m.2.url, title: m.2.name, titleHits: m.3,
                       subtitle: subfolder.isEmpty ? folderPath : subfolder, subtitleHits: [], headingIndex: nil,
                       glyph: ext.isEmpty ? "T" : String(ext.prefix(2)).uppercased())
        }
        r.headings = headMatches.prefix(12).map { m in headingRow(id(), file: m.1, heading: m.2, hits: m.3, fileHits: []) }
        return r
    }

    /// The path as typed, when it exists, then what it could be completed to.
    private func pathRows(_ id: () -> Int) -> [Row] {
        var rows: [Row] = []
        let typed = PathCompletion.resolve(query, root: root)
        var isDir: ObjCBool = false
        if let typed, FileManager.default.fileExists(atPath: typed.path, isDirectory: &isDir) {
            rows.append(Row(id: id(), kind: .path, url: typed, title: "打开“\(typed.lastPathComponent)”", titleHits: [],
                            subtitle: typed.abbreviatedPath, subtitleHits: [], headingIndex: nil, glyph: "↵",
                            isFolder: isDir.boolValue))
        }
        for c in PathCompletion.candidates(query, root: root) where c.url != typed {
            let ext = c.url.pathExtension
            rows.append(Row(id: id(), kind: .path, url: c.url, title: c.url.lastPathComponent + (c.isFolder ? "/" : ""),
                            titleHits: [], subtitle: c.text, subtitleHits: [], headingIndex: nil,
                            glyph: c.isFolder ? "/" : (ext.isEmpty ? "T" : String(ext.prefix(2)).uppercased()),
                            completion: c.text, isFolder: c.isFolder))
        }
        return rows
    }

    /// Tab: the selected path row's completion in the field.
    func complete() -> Bool {
        let rows = results
        guard rows.paths else { return false }
        let all = rows.all
        let pick = all.indices.contains(selection) && all[selection].completion != nil ? all[selection] : all.first { $0.completion != nil }
        guard let text = pick?.completion else { return false }
        query = text
        return true
    }

    /// `fileHits` are in the file name, which ends the path shown.
    private func headingRow(_ id: Int, file: IndexedFile, heading: DocHeading, hits: [Int], fileHits: [Int]) -> Row {
        let level = Self.levelNames[min(max(heading.level, 1), 6) - 1]
        let offset = file.relativePath.count - file.name.count
        return Row(id: id, kind: .heading, url: file.url, title: heading.text, titleHits: hits,
                   subtitle: file.relativePath + " · " + level, subtitleHits: fileHits.map { $0 + offset },
                   headingIndex: heading.index, glyph: "#")
    }
}

struct QuickOpenPanel: View {
    @Bindable var quickOpen: QuickOpen
    /// The row, and whether ⌥ was held (⌥↩, ⌥-click): in a new pane.
    let onPick: (QuickOpen.Row, Bool) -> Void
    let onClose: () -> Void
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme
    @AppStorage(AccentOption.storageKey) private var accent: AccentOption = .green

    var body: some View {
        let results = quickOpen.results
        let all = results.all
        let selection = min(quickOpen.selection, max(0, all.count - 1))
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(quickOpen.purpose.prompt, text: $quickOpen.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 18))
                    .focused($focused)
                    .onSubmit { if all.indices.contains(selection) { onPick(all[selection], false) } }
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.option), all.indices.contains(selection) else { return .ignored }
                        onPick(all[selection], true)
                        return .handled
                    }
                    .onKeyPress(.tab) { quickOpen.complete() ? .handled : .ignored }
                    .onKeyPress(.downArrow) { move(1, count: all.count); return .handled }
                    .onKeyPress(.upArrow) { move(-1, count: all.count); return .handled }
                    .onExitCommand(perform: onClose)
                if results.scoped {
                    Text("标题")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .foregroundStyle(accentText)
                        .background(Capsule().fill(.tint.opacity(scheme == .dark ? 0.3 : 0.16)))
                }
            }
            .padding(.horizontal, 20)
            .frame(height: 56)
            Divider().opacity(0.6)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !results.files.isEmpty {
                            groupTitle(results.paths ? "路径" : "文件")
                            ForEach(results.files) { row($0, selected: $0.id == selection) }
                        }
                        if !results.headings.isEmpty {
                            groupTitle(results.scoped ? "标题" : "文档中的标题")
                            ForEach(results.headings) { row($0, selected: $0.id == selection) }
                        }
                        if all.isEmpty {
                            Text(results.paths ? "没有这个路径" : "没有匹配的文件或标题")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 28)
                        }
                    }
                    .padding(EdgeInsets(top: 6, leading: 8, bottom: 8, trailing: 8))
                }
                .frame(maxHeight: 470)
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: quickOpen.selection) { _, i in proxy.scrollTo(i) }
            }
        }
        .frame(width: 640)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onAppear { focused = true }
        .accessibilityLabel(quickOpen.purpose == .path ? "打开路径" : "快速跳转")
    }

    private var accentText: Color { scheme == .dark ? .white : accent.color }

    private func move(_ delta: Int, count: Int) {
        guard count > 0 else { return }
        quickOpen.selection = (min(quickOpen.selection, count - 1) + delta + count) % count
    }

    private func groupTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(EdgeInsets(top: 10, leading: 12, bottom: 4, trailing: 12))
    }

    private func row(_ row: QuickOpen.Row, selected: Bool) -> some View {
        Button { onPick(row, NSEvent.modifierFlags.contains(.option)) } label: {
            HStack(spacing: 12) {
                Text(row.glyph)
                    .font(.system(size: row.glyph.count > 1 ? 10 : 13, weight: .bold))
                    .foregroundStyle(row.kind == .heading ? AnyShapeStyle(accentText) : AnyShapeStyle(.secondary))
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(row.kind == .heading ? AnyShapeStyle(.tint.opacity(scheme == .dark ? 0.3 : 0.16)) : AnyShapeStyle(.quaternary.opacity(0.6)))
                    )
                VStack(alignment: .leading, spacing: 1) {
                    Text(Fuzzy.highlighted(row.title, row.titleHits, color: accentText))
                        .font(.system(size: 14))
                        .lineLimit(1)
                    Text(Fuzzy.highlighted(row.subtitle, row.subtitleHits, color: accentText))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? AnyShapeStyle(.tint.opacity(scheme == .dark ? 0.32 : 0.16)) : AnyShapeStyle(.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(row.id)
        .onHover { if $0 { quickOpen.selection = row.id } }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
