import SwiftUI

/// ⌘P: fuzzy jump across the folder's file names and Markdown headings (QuickOpen board).
/// `file#heading` narrows to the headings of matching files.
@Observable
final class QuickOpen {
    struct Row: Identifiable, Equatable {
        enum Kind { case file, heading }
        let id: Int
        let kind: Kind
        let url: URL
        let title: String
        let titleHits: [Int]
        /// File rows: the folder. Heading rows: the file name (hits for `file#…`) and the heading level.
        let subtitle: String
        let subtitleHits: [Int]
        let headingIndex: Int?
        let glyph: String
    }

    struct Results {
        var files: [Row] = []
        var headings: [Row] = []
        var scoped = false
        var all: [Row] { files + headings }
    }

    var query = "" {
        didSet { if query != oldValue { selection = 0 } }
    }
    var selection = 0
    private(set) var headings: [URL: [DocHeading]] = [:]
    let files: [FolderFile]
    let folderPath: String

    init(folder: FolderModel?) {
        files = folder?.files ?? []
        folderPath = folder?.url.abbreviatedPath ?? ""
        let markdown = files.filter { FileKind(url: $0.url).isMarkdown }.map(\.url)
        Task { [weak self] in
            let index = await Task.detached(priority: .userInitiated) { Self.loadHeadings(markdown) }.value
            self?.headings = index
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

        if let hash = query.firstIndex(of: "#") {
            r.scoped = true
            let fq = query[..<hash].trimmingCharacters(in: .whitespaces)
            let hq = query[query.index(after: hash)...].trimmingCharacters(in: .whitespaces)
            var found: [(Double, FolderFile, DocHeading, [Int], [Int])] = []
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
        var fileMatches: [(Double, Int, FolderFile, [Int])] = []
        var headMatches: [(Double, FolderFile, DocHeading, [Int])] = []
        for (order, file) in files.enumerated() {
            if let fh = Fuzzy.match(file.name, q) { fileMatches.append((Fuzzy.score(fh), order, file, fh)) }
            guard !q.isEmpty, let heads = headings[file.url] else { continue }
            for h in heads {
                if let hh = Fuzzy.match(h.text, q) { headMatches.append((Fuzzy.score(hh) + 2, file, h, hh)) }
            }
        }
        // Ties (and an empty query) keep the folder's newest-first order.
        fileMatches.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        headMatches.sort { $0.0 < $1.0 }
        r.files = fileMatches.prefix(q.isEmpty ? 10 : 8).map { m in
            let ext = m.2.url.pathExtension
            return Row(id: id(), kind: .file, url: m.2.url, title: m.2.name, titleHits: m.3,
                       subtitle: folderPath, subtitleHits: [], headingIndex: nil,
                       glyph: ext.isEmpty ? "T" : String(ext.prefix(2)).uppercased())
        }
        r.headings = headMatches.prefix(12).map { m in headingRow(id(), file: m.1, heading: m.2, hits: m.3, fileHits: []) }
        return r
    }

    private func headingRow(_ id: Int, file: FolderFile, heading: DocHeading, hits: [Int], fileHits: [Int]) -> Row {
        let level = Self.levelNames[min(max(heading.level, 1), 6) - 1]
        return Row(id: id, kind: .heading, url: file.url, title: heading.text, titleHits: hits,
                   subtitle: file.name + " · " + level, subtitleHits: fileHits, headingIndex: heading.index, glyph: "#")
    }
}

struct QuickOpenPanel: View {
    @Bindable var quickOpen: QuickOpen
    let onPick: (QuickOpen.Row) -> Void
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
                TextField("跳转到文件或标题", text: $quickOpen.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 18))
                    .focused($focused)
                    .onSubmit { if all.indices.contains(selection) { onPick(all[selection]) } }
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
                            groupTitle("文件")
                            ForEach(results.files) { row($0, selected: $0.id == selection) }
                        }
                        if !results.headings.isEmpty {
                            groupTitle(results.scoped ? "标题" : "文档中的标题")
                            ForEach(results.headings) { row($0, selected: $0.id == selection) }
                        }
                        if all.isEmpty {
                            Text("没有匹配的文件或标题")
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
        .accessibilityLabel("快速跳转")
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
        Button { onPick(row) } label: {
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
