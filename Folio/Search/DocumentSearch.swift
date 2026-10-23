import SwiftUI

/// ⌘F: search in the open document, in the right column's search card (Main board). The page finds the matches;
/// picking one scrolls to it and marks it with the accent sweep and wavy underline.
@Observable
final class DocumentSearch {
    struct Item: Identifiable, Equatable {
        let id: Int
        let section: String
        let before: String
        let match: String
        let after: String
    }

    /// While the search card shows this pane's search: the page marks the matches.
    private(set) var isOpen = false
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            selection = 0
            picked = nil
            schedule()
        }
    }
    private(set) var items: [Item] = []
    /// All matches in the document; `items` holds the first few hundred.
    private(set) var count = 0
    var selection = 0
    /// The match the page last scrolled to.
    private(set) var picked: Int?
    /// ⌘F asked for the field; the field takes the keyboard once it is in the window and clears this.
    var wantsFocus = false

    @ObservationIgnored weak var bridge: WebBridge?
    @ObservationIgnored private var task: Task<Void, Never>?

    /// The card shows this search: the page marks the matches again.
    func open() {
        guard !isOpen else { return }
        isOpen = true
        if !query.isEmpty { schedule(delay: 0) }
    }

    /// The card is folded, hidden or shows another pane: the page forgets the matches; the query stays.
    func close() {
        guard isOpen else { return }
        isOpen = false
        picked = nil
        task?.cancel()
        bridge?.send(.clearSearch)
    }

    func focus() {
        wantsFocus = true
    }

    /// Esc: clears the query; false when it was already empty.
    @discardableResult
    func escape() -> Bool {
        guard !query.isEmpty else { return false }
        query = ""
        return true
    }

    func move(_ delta: Int) {
        guard count > 0 else { return }
        selection = (selection + delta + count) % count
    }

    func pick(_ index: Int) {
        guard index < count else { return }
        selection = index
        picked = index
        bridge?.send(.pick(index))
    }

    /// Return in the field: the highlighted match, then the ones after it.
    func submit() {
        if picked == selection { step(1) } else { pick(selection) }
    }

    /// ⌘G / ⇧⌘G: jump straight to the next or previous match.
    func step(_ delta: Int) {
        guard count > 0 else { return }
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

/// The search card's body: the field with the match count, then every match with the section it is in. Return goes
/// to the highlighted match and then the ones after it; Esc clears the field, then gives the keyboard back to the page.
struct DocumentSearchView: View {
    @Bindable var search: DocumentSearch
    /// Off for files that aren't shown as text.
    let enabled: Bool
    let onDone: () -> Void
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme
    @AppStorage(AccentOption.storageKey) private var accent: AccentOption = .green

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            field
            if !enabled {
                hint("这个文件不能搜索。")
            } else if search.query.isEmpty {
                hint("输入文字，在当前文件里查找。")
            } else if search.items.isEmpty {
                hint("没有找到“\(search.query)”")
            } else {
                LazyVStack(spacing: 2) {
                    ForEach(search.items) { item in
                        row(item)
                            .id(InspectorSection.matchID(item.id))
                    }
                }
                if search.count > search.items.count {
                    hint("只列出前 \(search.items.count) 处，⌘G 可以继续往后跳。")
                }
            }
        }
        .onAppear(perform: takeFocus)
        .onChange(of: search.wantsFocus) { takeFocus() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("在文件中查找")
    }

    private var field: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("搜索", text: $search.query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
                .disabled(!enabled)
                .onSubmit { search.submit() }
                .onKeyPress(.downArrow) { search.move(1); return .handled }
                .onKeyPress(.upArrow) { search.move(-1); return .handled }
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    search.step(-1)
                    return .handled
                }
                .onExitCommand { if !search.escape() { onDone() } }
            if !search.query.isEmpty {
                let n = search.count
                Text(n >= 1000 ? "999+" : "\(n)")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 7)
                    .frame(minWidth: 22, minHeight: 20)
                    .foregroundStyle(n > 0 ? AnyShapeStyle(accentText) : AnyShapeStyle(.secondary))
                    .background(Capsule().fill(n > 0 ? AnyShapeStyle(.tint.opacity(scheme == .dark ? 0.28 : 0.16)) : AnyShapeStyle(.quaternary)))
                    .accessibilityLabel(n > 0 ? "\(n) 个结果" : "无结果")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 32)
        .background(Capsule().fill(Color(nsColor: .textBackgroundColor).opacity(scheme == .dark ? 0.12 : 1)))
        .overlay(Capsule().strokeBorder(Color(nsColor: Palette.separator), lineWidth: 0.5))
        .contentShape(Capsule())
        .onTapGesture { focused = true }
    }

    private var accentText: Color { scheme == .dark ? .white : accent.color }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
    }

    private func takeFocus() {
        guard search.wantsFocus else { return }
        search.wantsFocus = false
        // Once the field is in the window: a card that has just appeared takes it a moment later.
        DispatchQueue.main.async { focused = true }
    }

    private func row(_ item: DocumentSearch.Item) -> some View {
        let selected = item.id == search.selection
        var line = AttributedString(item.before)
        var hit = AttributedString(item.match)
        hit.inlinePresentationIntent = .stronglyEmphasized
        hit.foregroundColor = accentText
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
                    .font(.system(size: 12))
                    .lineLimit(2)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? AnyShapeStyle(.tint.opacity(scheme == .dark ? 0.3 : 0.16)) : AnyShapeStyle(.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
