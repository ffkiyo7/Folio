import SwiftUI

/// The right column's cards, top to bottom by default.
enum InspectorSection: String, CaseIterable, Identifiable {
    case search, comments, notes, timeline

    static let visibleKey = "inspectorVisible"
    static let orderKey = "inspectorOrder"
    static let widthKey = "inspectorWidth"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .search: "搜索"
        case .comments: "评论"
        case .notes: "批注"
        case .timeline: "时间线"
        }
    }

    /// A search result's scroll id in the column.
    static func matchID(_ index: Int) -> String { "match-\(index)" }

    /// A saved order ("notes,search,…"), with sections it lacks at the end and unknown ones dropped.
    static func order(from saved: String?) -> [InspectorSection] {
        var order: [InspectorSection] = []
        for name in (saved ?? "").split(separator: ",") {
            if let section = InspectorSection(rawValue: String(name)), !order.contains(section) { order.append(section) }
        }
        return order + allCases.filter { !order.contains($0) }
    }

    /// `order` with `section` at `index`, the others keeping their order.
    static func moving(_ section: InspectorSection, to index: Int, in order: [InspectorSection]) -> [InspectorSection] {
        var order = order.filter { $0 != section }
        order.insert(section, at: min(max(index, 0), order.count))
        return order
    }
}

/// Where to scroll the right column: a card (its section's raw value) or a note (its id). The serial makes asking
/// twice for the same place a change.
struct InspectorReveal: Equatable {
    let target: String
    let serial: Int
}

/// The right column (Inspector board, after Claude's desktop app): 搜索, 批注 and 时间线 as cards, one under the
/// other, on the sidebar's material and as tall as the window. A card folds by its title row and moves by the grip
/// at its top right; the column scrolls as a whole, apart from the page, whose scroll bar is at the window's edge
/// past it (EdgeScroller). Its left edge sets its width.
struct Inspector: View {
    @Bindable var model: ReaderModel
    /// The widest the window leaves room for.
    let limit: Double
    @AppStorage(InspectorSection.widthKey) private var width: Double = Inspector.defaultWidth
    @State private var frames: [InspectorSection: CGRect] = [:]
    @State private var drag: CardDrag?

    static let space = "inspector"
    static let defaultWidth: Double = 300
    static let widthRange: ClosedRange<Double> = 240...480

    struct CardDrag {
        let section: InspectorSection
        /// The card's top when the drag began, and how far the pointer has moved since.
        let startTop: Double
        var translation: Double = 0
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(model.inspectorOrder) { section in
                        card(section)
                    }
                }
                .padding(EdgeInsets(top: 4, leading: 10, bottom: 14, trailing: 18))
                .coordinateSpace(.named(Self.space))
            }
            // The page's scroll bar is at the column's right edge; one there for the column too would read as the same.
            .scrollIndicators(.never)
            .onChange(of: model.inspectorReveal) { _, reveal in
                guard let reveal else { return }
                // After a card that has just unfolded or appeared is laid out.
                DispatchQueue.main.async {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(reveal.target, anchor: InspectorSection(rawValue: reveal.target) == nil ? .center : .top)
                    }
                }
            }
            .onChange(of: model.focused.search.selection) { _, index in
                proxy.scrollTo(InspectorSection.matchID(index))
            }
        }
        .padding(.top, ReaderHeader.height)
        .frame(width: width)
        .background { SidebarMaterial().ignoresSafeArea() }
        .overlay(alignment: .leading) { InspectorEdge(width: $width, limit: limit) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("右侧栏")
    }

    private func card(_ section: InspectorSection) -> some View {
        let dragging = drag?.section == section
        return InspectorCard(
            title: section.title,
            folded: model.foldedSections.contains(section),
            dragging: dragging,
            canMoveUp: model.inspectorOrder.first != section,
            canMoveDown: model.inspectorOrder.last != section,
            onFold: { model.setFolded(section, !model.foldedSections.contains(section)) },
            onMove: { step in move(section, by: step) },
            grip: gripGesture(section)
        ) {
            accessory(section)
        } content: {
            content(section)
        }
        .id(section.rawValue)
        .offset(y: dragOffset(section))
        .zIndex(dragging ? 1 : 0)
        // Measured after the offset, so the frame is where the card is laid out, not where it is drawn.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frames[section] = $0 }
    }

    @ViewBuilder private func accessory(_ section: InspectorSection) -> some View {
        switch section {
        case .search, .timeline:
            EmptyView()
        case .comments:
            let comments = model.focused.comments
            if !comments.threads.isEmpty {
                Text("\(comments.threads.count)")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            if comments.needsAttention {
                Circle().fill(.tint).frame(width: 6, height: 6)
                    .accessibilityLabel(comments.hasUnread ? "有新回复" : "有待确认评论")
            }
            if comments.available && !comments.open.isEmpty {
                Button {
                    comments.copyPrompt()
                } label: {
                    Image(systemName: "paperplane")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("拷贝待处理评论给 Agent")
                .accessibilityLabel("拷贝待处理评论给 Agent")
            }
        case .notes:
            let count = model.focused.annotations.count
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func content(_ section: InspectorSection) -> some View {
        let pane = model.focused
        switch section {
        case .search:
            DocumentSearchView(search: pane.search, enabled: pane.content == .text, onDone: model.focusPage)
        case .comments:
            if pane.fileURL == nil {
                InspectorMessage(title: "没有打开的文件")
            } else {
                CommentsView(pane: pane, comments: pane.comments)
                    .id(pane.id)
            }
        case .notes:
            if pane.fileURL == nil {
                InspectorMessage(title: "没有打开的文件")
            } else {
                NotesView(pane: pane, model: model)
                    .id(pane.id)
            }
        case .timeline:
            if model.comparing {
                InspectorMessage(title: "正在标出差异", detail: "不再标出差异后，可以在这里看文件的历史。")
            } else if let timeline = pane.timeline {
                VersionList(timeline: timeline)
            } else if pane.content == .text {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            } else {
                InspectorMessage(title: "这个文件没有可以查看的历史")
            }
        }
    }

    // MARK: Moving cards

    private func move(_ section: InspectorSection, by step: Int) {
        guard let index = model.inspectorOrder.firstIndex(of: section) else { return }
        withAnimation(.easeOut(duration: 0.2)) { model.moveSection(section, to: index + step) }
    }

    /// The dragged card follows the pointer; the cards it passes make room.
    private func dragOffset(_ section: InspectorSection) -> Double {
        guard let drag, drag.section == section, let frame = frames[section] else { return 0 }
        return drag.startTop + drag.translation - frame.minY
    }

    private func gripGesture(_ section: InspectorSection) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if drag?.section != section { drag = CardDrag(section: section, startTop: Double(frames[section]?.minY ?? 0)) }
                drag?.translation = value.translation.height
                reorder()
            }
            .onEnded { _ in
                withAnimation(.easeOut(duration: 0.2)) { drag = nil }
            }
    }

    /// A card moves past a neighbor once its far edge crosses the neighbor's middle.
    private func reorder() {
        guard let drag, let frame = frames[drag.section],
              let index = model.inspectorOrder.firstIndex(of: drag.section) else { return }
        let top = drag.startTop + drag.translation
        let order = model.inspectorOrder
        if index + 1 < order.count, let next = frames[order[index + 1]], top + frame.height > next.midY {
            move(drag.section, by: 1)
        } else if index > 0, let previous = frames[order[index - 1]], top < previous.midY {
            move(drag.section, by: -1)
        }
    }
}

/// One card: a title row that folds it, with the grip at the right, and the content under it.
private struct InspectorCard<Accessory: View, Content: View, Grip: Gesture>: View {
    let title: String
    let folded: Bool
    let dragging: Bool
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onFold: () -> Void
    let onMove: (Int) -> Void
    let grip: Grip
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let content: Content
    @State private var hover = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(folded ? 0 : 90))
                    .frame(width: 12)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                accessory
                Spacer(minLength: 4)
                GripDots(active: dragging)
                    .opacity(hover || dragging ? 1 : 0)
                    .onTapGesture {} // a click on the grip doesn't fold the card
                    .gesture(grip)
            }
            .padding(.leading, 10)
            .padding(.trailing, 4)
            .frame(height: 34)
            .contentShape(Rectangle())
            .onTapGesture(perform: onFold)
            .contextMenu {
                Button(folded ? "展开" : "折叠", action: onFold)
                Divider()
                Button("上移") { onMove(-1) }.disabled(!canMoveUp)
                Button("下移") { onMove(1) }.disabled(!canMoveDown)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(title)
            .accessibilityValue(folded ? "已折叠" : "已展开")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onFold() }
            .accessibilityAction(named: "上移") { if canMoveUp { onMove(-1) } }
            .accessibilityAction(named: "下移") { if canMoveDown { onMove(1) } }

            if !folded {
                content
                    .padding(EdgeInsets(top: 0, leading: 8, bottom: 10, trailing: 8))
                    .transition(.opacity)
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: Palette.card)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(nsColor: Palette.separator), lineWidth: 0.5))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(dragging ? 0.16 : 0), radius: 12, y: 4)
        .onHover { hover = $0 }
    }
}

/// Six dots: drag here to move the card.
private struct GripDots: View {
    let active: Bool
    @State private var hover = false

    var body: some View {
        Canvas { context, _ in
            for column in 0..<2 {
                for row in 0..<3 {
                    let dot = CGRect(x: Double(column) * 5, y: Double(row) * 5, width: 2.5, height: 2.5)
                    context.fill(Path(ellipseIn: dot), with: .style(.secondary))
                }
            }
        }
        .frame(width: 7.5, height: 12.5)
        .padding(.horizontal, 7)
        .frame(height: 30)
        .contentShape(Rectangle())
        .onHover { inside in
            guard inside != hover else { return }
            hover = inside
            if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
        }
        .onChange(of: active) { _, now in
            if now { NSCursor.closedHand.set() } else if hover { NSCursor.openHand.set() }
        }
        .help("拖动以调整顺序")
        .accessibilityHidden(true)
    }
}

/// A short note in a card's place.
struct InspectorMessage: View {
    let title: String
    var detail: String?

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
            if let detail {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
    }
}

/// A hairline between page and column that also resizes the column.
private struct InspectorEdge: View {
    @Binding var width: Double
    let limit: Double
    @State private var start: Double?
    @State private var hover = false

    var body: some View {
        Rectangle()
            .fill(Color(nsColor: Palette.separator))
            .frame(width: 0.5)
            .ignoresSafeArea()
            .overlay {
                Color.clear
                    .frame(width: 8)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside != hover {
                            hover = inside
                            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let from = start ?? width
                                if start == nil { start = from }
                                let range = Inspector.widthRange
                                width = min(max(from - value.translation.width, range.lowerBound), max(range.lowerBound, min(range.upperBound, limit)))
                            }
                            .onEnded { _ in start = nil }
                    )
                    .accessibilityLabel("拖动调整右侧栏宽度")
            }
    }
}
