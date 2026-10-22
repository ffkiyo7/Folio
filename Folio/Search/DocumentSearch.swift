import SwiftUI

/// ⌘F: search in the open document (Main board). The page finds the matches; picking one scrolls to it and
/// marks it with the accent sweep and wavy underline.
@Observable
final class DocumentSearch {
    struct Item: Identifiable, Equatable {
        let id: Int
        let section: String
        let before: String
        let match: String
        let after: String
    }

    var isOpen = false
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            showResults = !query.isEmpty
            selection = 0
            schedule()
        }
    }
    private(set) var items: [Item] = []
    /// All matches in the document; `items` holds the first few hundred.
    private(set) var count = 0
    var selection = 0
    var showResults = false
    /// Bumped to move keyboard focus into the field.
    private(set) var focusRequest = 0

    @ObservationIgnored weak var bridge: WebBridge?
    @ObservationIgnored private var task: Task<Void, Never>?

    func open() {
        isOpen = true
        showResults = !query.isEmpty
        focusRequest += 1
        if !query.isEmpty { schedule(delay: 0) }
    }

    func close() {
        isOpen = false
        showResults = false
        task?.cancel()
        bridge?.clearSearch()
    }

    /// Esc: clear the query first, close when it is already empty.
    func escape() {
        if query.isEmpty { close() } else { query = "" }
    }

    func move(_ delta: Int) {
        guard count > 0 else { return }
        selection = (selection + delta + count) % count
        showResults = true
    }

    func pick(_ index: Int) {
        guard index < count else { return }
        selection = index
        showResults = false
        bridge?.pick(index)
    }

    /// ⌘G / ⇧⌘G: jump straight to the next or previous match.
    func step(_ delta: Int) {
        guard count > 0 else {
            if !isOpen { open() }
            return
        }
        pick((selection + delta + count) % count)
    }

    /// After the document re-renders, matches point at new nodes.
    func refresh() {
        guard isOpen, !query.isEmpty else { return }
        schedule(delay: 0)
    }

    private func schedule(delay: Double = 0.12) {
        task?.cancel()
        let q = query
        task = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled, let self, let bridge = self.bridge else { return }
            let (count, items) = await bridge.search(q)
            guard !Task.isCancelled, q == self.query else { return }
            self.count = count
            self.items = items
            if self.selection >= max(count, 1) { self.selection = 0 }
        }
    }
}

// MARK: - Views

/// The search capsule in the toolbar: field plus result count. No clear button inside; Esc clears.
struct DocumentSearchField: View {
    @Bindable var search: DocumentSearch
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme
    @AppStorage(AccentOption.storageKey) private var accent: AccentOption = .green

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("搜索", text: $search.query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
                .onSubmit { search.pick(search.selection) }
                .onKeyPress(.downArrow) { search.move(1); return .handled }
                .onKeyPress(.upArrow) { search.move(-1); return .handled }
                .onExitCommand { search.escape() }
            if !search.query.isEmpty {
                let n = search.count
                Text(n >= 1000 ? "999+" : "\(n)")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 7)
                    .frame(minWidth: 22, minHeight: 20)
                    .foregroundStyle(n > 0 ? AnyShapeStyle(scheme == .dark ? .white : accent.color) : AnyShapeStyle(.secondary))
                    .background(Capsule().fill(n > 0 ? AnyShapeStyle(.tint.opacity(scheme == .dark ? 0.28 : 0.16)) : AnyShapeStyle(.quaternary)))
                    .accessibilityLabel(n > 0 ? "\(n) 个结果" : "无结果")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .frame(width: 250, height: 36)
        // The whole capsule is the field: a press in its padding focuses it instead of falling through
        // to the header's window drag area.
        .contentShape(Capsule())
        .onTapGesture { focused = true }
        .onChange(of: search.focusRequest) { focused = true }
        .onChange(of: search.isOpen) { _, open in if !open { focused = false } }
        .onChange(of: focused) { _, now in
            if now && !search.query.isEmpty { search.showResults = true }
        }
    }
}

/// Results under the field: the section each hit is in, and the hit in context.
struct DocumentSearchResults: View {
    let search: DocumentSearch
    @Environment(\.colorScheme) private var scheme
    @AppStorage(AccentOption.storageKey) private var accent: AccentOption = .green

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if search.items.isEmpty {
                Text("没有找到“\(search.query)”")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(search.items) { item in
                                row(item)
                                    .id(item.id)
                            }
                        }
                    }
                    .frame(maxHeight: 360)
                    .onChange(of: search.selection) { _, i in proxy.scrollTo(i) }
                }
            }
        }
        .padding(6)
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityLabel("搜索结果")
    }

    private func row(_ item: DocumentSearch.Item) -> some View {
        let selected = item.id == search.selection
        var line = AttributedString(item.before)
        var hit = AttributedString(item.match)
        hit.inlinePresentationIntent = .stronglyEmphasized
        hit.foregroundColor = scheme == .dark ? .white : accent.color
        line += hit
        line += AttributedString(item.after)
        return Button {
            search.pick(item.id)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                if !item.section.isEmpty {
                    Text(item.section)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(line)
                    .font(.system(size: 13))
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Color(nsColor: Palette.selection) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { search.selection = item.id } }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
