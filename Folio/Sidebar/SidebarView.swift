import SwiftUI

/// Outline on top, the folder's files below, split by a draggable divider (Main board). Each scrolls on its own; the
/// files keep their height when the file has no outline, so they don't jump to the top.
struct SidebarView: View {
    static let widthKey = "sidebarWidth"
    static let defaultWidth: Double = 244

    let model: ReaderModel
    @AppStorage("filesHeight") private var storedFilesHeight: Double = 0 // 0: not dragged yet, use a third
    @AppStorage("filesCollapsed") private var filesCollapsed = false
    @State private var dragStartHeight: Double?
    @State private var dividerHover = false

    private static let minFilesHeight: Double = 130 // about three rows plus the filter field
    private static let minOutlineHeight: Double = 110

    var body: some View {
        if let search = model.folderSearch {
            FolderSearchView(search: search, onPick: model.pickFolderHit, onClose: model.closeFolderSearch)
        } else {
            split
        }
    }

    private var split: some View {
        GeometryReader { geo in
            let filesHeight = clampedFilesHeight(total: geo.size.height)
            VStack(spacing: 0) {
                if model.outline.isEmpty {
                    Spacer(minLength: 0)
                } else {
                    OutlineList(model: model)
                        .frame(maxHeight: .infinity)
                }
                if let folder = model.folder {
                    divider(total: geo.size.height, enabled: !filesCollapsed)
                    FilesSection(model: model, folder: folder, collapsed: $filesCollapsed)
                        .frame(height: filesCollapsed ? nil : filesHeight)
                }
            }
            .animation(dragStartHeight == nil ? .smooth(duration: 0.26) : nil, value: filesCollapsed)
        }
    }

    private func clampedFilesHeight(total: Double) -> Double {
        let wanted = storedFilesHeight > 0 ? storedFilesHeight : total / 3
        return min(max(wanted, Self.minFilesHeight), max(Self.minFilesHeight, total - Self.minOutlineHeight))
    }

    private func divider(total: Double, enabled: Bool) -> some View {
        Rectangle()
            .fill((dividerHover || dragStartHeight != nil) && enabled ? AnyShapeStyle(.tint.opacity(0.7)) : AnyShapeStyle(Color(nsColor: Palette.separator)))
            .frame(height: 0.5)
            .padding(.horizontal, 8)
            .overlay {
                if enabled {
                    Color.clear
                        .frame(height: 10)
                        .contentShape(Rectangle())
                        .onHover { inside in
                            dividerHover = inside
                            if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                .onChanged { value in
                                    let start = dragStartHeight ?? clampedFilesHeight(total: total)
                                    if dragStartHeight == nil { dragStartHeight = start }
                                    storedFilesHeight = min(max(start - value.translation.height, Self.minFilesHeight), total - Self.minOutlineHeight)
                                }
                                .onEnded { _ in dragStartHeight = nil }
                        )
                        .accessibilityLabel("拖动调整大纲和文件的高度")
                }
            }
            .animation(.easeOut(duration: 0.15), value: dividerHover)
    }
}

/// The focused pane's headings. A heading with deeper ones under it folds by its chevron; folding starts over with
/// each file.
struct OutlineList: View {
    let model: ReaderModel
    @State private var folded: Set<String> = []

    var body: some View {
        let outline = model.outline
        let minLevel = outline.map(\.level).min() ?? 1
        let parents = OutlineFolding.parents(outline)
        let current = OutlineFolding.shown(for: model.currentHeading, in: outline, folded: folded)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(OutlineFolding.visible(outline, folded: folded)) { item in
                        OutlineRow(item: item, indent: item.level - minLevel, current: item.id == current,
                                   foldable: parents.contains(item.id), folded: folded.contains(item.id),
                                   onFold: { toggle(item.id) }) {
                            model.scrollTo(heading: item.id)
                        }
                        .id(item.id)
                        .contextMenu {
                            if parents.contains(item.id) {
                                Button(folded.contains(item.id) ? "展开" : "折叠") { toggle(item.id) }
                                Divider()
                            }
                            Button("全部折叠") { withAnimation(.easeOut(duration: 0.18)) { folded = parents } }
                                .disabled(parents.isEmpty || folded.isSuperset(of: parents))
                            Button("全部展开") { withAnimation(.easeOut(duration: 0.18)) { folded = [] } }
                                .disabled(folded.isDisjoint(with: parents))
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .onChange(of: current) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id) }
            }
        }
        .onChange(of: model.fileURL) { folded = [] }
        .accessibilityLabel("大纲")
    }

    private func toggle(_ id: String) {
        withAnimation(.easeOut(duration: 0.18)) {
            if folded.contains(id) { folded.remove(id) } else { folded.insert(id) }
        }
    }
}

private struct OutlineRow: View {
    let item: OutlineItem
    let indent: Int
    let current: Bool
    let foldable: Bool
    let folded: Bool
    let onFold: () -> Void
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onFold) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(folded ? 0 : 90))
                    .frame(width: 16, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(foldable ? 1 : 0)
            .disabled(!foldable)
            .accessibilityLabel(folded ? "展开「\(item.text)」" : "折叠「\(item.text)」")
            .accessibilityHidden(!foldable)
            Text(item.text)
                .font(.system(size: 13, weight: current ? .semibold : .regular))
                .foregroundStyle(current ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.vertical, 6)
                .padding(.trailing, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: action)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { action() }
        }
        .padding(.leading, 2 + Double(indent) * 12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hover ? Color(nsColor: Palette.selection).opacity(0.6) : .clear)
        )
        .onHover { hover = $0 }
        .help(item.text)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}
