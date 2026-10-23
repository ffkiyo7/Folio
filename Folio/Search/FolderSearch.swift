import SwiftUI

/// ⇧⌘F: full-text search across the window's folder, subfolders included (FolderSearch board). Replaces the sidebar
/// while open; picking a hit opens the file and marks the hit the same way as in-document search.
@Observable
final class FolderSearch {
    struct Hit: Identifiable, Hashable, Sendable {
        var id: Int { line }
        /// 0-based source line.
        let line: Int
        let before: String
        let match: String
        let after: String
    }

    struct Group: Identifiable, Sendable {
        var id: URL { url }
        let url: URL
        /// From the folder searched.
        let path: String
        let hits: [Hit]
    }

    var query = "" {
        didSet { if query != oldValue { schedule() } }
    }
    private(set) var groups: [Group] = []
    private(set) var searching = false
    var current: (url: URL, line: Int)?
    let root: URL
    /// Bumped to move keyboard focus into the field.
    private(set) var focusRequest = 0

    @ObservationIgnored private var task: Task<Void, Never>?
    /// Built by the first search, then kept while the search is open.
    @ObservationIgnored private var files: [IndexedFile]?

    init(root: URL) {
        self.root = root
    }

    var name: String { FileManager.default.displayName(atPath: root.path) }

    func focus() { focusRequest += 1 }

    var total: Int { groups.reduce(0) { $0 + $1.hits.count } }

    var summary: String {
        guard !query.isEmpty else { return "" }
        if searching && groups.isEmpty { return "正在搜索…" }
        return total == 0 ? "没有结果" : "\(groups.count) 个文件中有 \(total) 处结果"
    }

    private func schedule() {
        task?.cancel()
        let q = query
        guard !q.isEmpty else {
            groups = []
            searching = false
            return
        }
        searching = true
        let root = root
        let known = files
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            let work = Task.detached(priority: .userInitiated) { () -> ([IndexedFile], [Group]) in
                let files = known ?? FileIndex.files(in: root)
                return (files, Self.search(q, in: files))
            }
            // A newer query cancels this one, and with it the search still running.
            let (files, found) = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard let self else { return }
            if self.files == nil { self.files = files }
            guard !Task.isCancelled, q == self.query else { return }
            self.groups = found
            self.searching = false
        }
    }

    nonisolated static func search(_ query: String, in files: [IndexedFile], maxTotal: Int = 2000) -> [Group] {
        var groups: [Group] = []
        var total = 0
        for file in files {
            if Task.isCancelled || total >= maxTotal { break }
            let url = file.url
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 5_000_000,
                  case .text(let loaded) = TextLoader.load(url, forceText: false) else { continue }
            let isMarkdown = FileKind(url: url).isMarkdown
            var hits: [Hit] = []
            var lineNo = 0
            loaded.text.enumerateLines { raw, stop in
                defer { lineNo += 1 }
                guard raw.range(of: query, options: [.caseInsensitive]) != nil else { return }
                let text = isMarkdown
                    ? String(raw.drop(while: { $0 == " " }).drop(while: { $0 == "#" }).drop(while: { $0 == " " }))
                    : raw.trimmingCharacters(in: .whitespaces)
                guard let r = text.range(of: query, options: [.caseInsensitive]) else { return }
                // A little context before the hit so long lines still show the keyword.
                let start = text.index(r.lowerBound, offsetBy: -10, limitedBy: text.startIndex) ?? text.startIndex
                let end = text.index(r.upperBound, offsetBy: 80, limitedBy: text.endIndex) ?? text.endIndex
                hits.append(Hit(
                    line: lineNo,
                    before: (start > text.startIndex ? "…" : "") + text[start..<r.lowerBound],
                    match: String(text[r]),
                    after: String(text[r.upperBound..<end])
                ))
                total += 1
                if hits.count >= 200 || total >= maxTotal { stop = true }
            }
            if !hits.isEmpty { groups.append(Group(url: url, path: file.relativePath, hits: hits)) }
        }
        return groups
    }
}

struct FolderSearchView: View {
    @Bindable var search: FolderSearch
    let onPick: (URL, FolderSearch.Hit) -> Void
    let onClose: () -> Void
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme
    @AppStorage(AccentOption.storageKey) private var accent: AccentOption = .green

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("在 \(search.name) 中搜索", text: $search.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($focused)
                    .onExitCommand {
                        if search.query.isEmpty { onClose() } else { search.query = "" }
                    }
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Capsule().fill(Color(nsColor: .textBackgroundColor).opacity(scheme == .dark ? 0.12 : 1)))
            .overlay(Capsule().strokeBorder(Color(nsColor: Palette.separator), lineWidth: 0.5))
            .padding(EdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10))

            if !search.summary.isEmpty {
                Text(search.summary)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(EdgeInsets(top: 6, leading: 20, bottom: 8, trailing: 20))
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(search.groups) { group in
                        groupHeader(group)
                        ForEach(group.hits) { hit in hitRow(group.url, hit) }
                    }
                }
                .padding(EdgeInsets(top: 0, leading: 8, bottom: 12, trailing: 8))
            }
            .frame(maxHeight: .infinity)
        }
        .onAppear { focused = true }
        .onChange(of: search.focusRequest) { focused = true }
        .accessibilityLabel("在文件夹中搜索")
    }

    private var accentText: Color { scheme == .dark ? .white : accent.color }

    private func groupHeader(_ group: FolderSearch.Group) -> some View {
        HStack(spacing: 6) {
            Image(nsImage: FileIcons.icon(for: group.url, size: 16))
                .resizable()
                .frame(width: 16, height: 16)
            Text(group.path)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(group.hits.count)")
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .padding(.top, 4)
    }

    private func hitRow(_ url: URL, _ hit: FolderSearch.Hit) -> some View {
        let current = search.current?.url == url && search.current?.line == hit.line
        var text = AttributedString(hit.before)
        var mid = AttributedString(hit.match)
        mid.inlinePresentationIntent = .stronglyEmphasized
        mid.foregroundColor = accentText
        text += mid
        text += AttributedString(hit.after)
        return Button { onPick(url, hit) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(hit.line + 1)")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 18, alignment: .trailing)
                Text(text)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(EdgeInsets(top: 5, leading: 27, bottom: 5, trailing: 10))
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(current ? AnyShapeStyle(.tint.opacity(scheme == .dark ? 0.3 : 0.16)) : AnyShapeStyle(.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}
