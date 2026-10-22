import SwiftUI

/// Outline on top, the folder's files below, split by a draggable divider (Main board).
/// Files without an outline give the whole sidebar to the files.
struct SidebarView: View {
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
            let hasOutline = !model.outline.isEmpty
            let filesHeight = clampedFilesHeight(total: geo.size.height)
            VStack(spacing: 0) {
                if hasOutline {
                    OutlineList(model: model)
                        .frame(maxHeight: .infinity)
                    divider(total: geo.size.height, enabled: !filesCollapsed)
                } else if filesCollapsed || model.folder == nil {
                    Spacer(minLength: 0)
                }
                if let folder = model.folder {
                    FilesSection(model: model, folder: folder, collapsed: $filesCollapsed)
                        .frame(height: hasOutline && !filesCollapsed ? filesHeight : nil)
                        .frame(maxHeight: hasOutline || filesCollapsed ? nil : .infinity, alignment: .top)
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

struct OutlineList: View {
    let model: ReaderModel

    var body: some View {
        let minLevel = model.outline.map(\.level).min() ?? 1
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(model.outline) { item in
                        OutlineRow(item: item, indent: item.level - minLevel, current: item.id == model.currentHeading) {
                            model.scrollTo(heading: item.id)
                        }
                        .id(item.id)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .onChange(of: model.currentHeading) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id) }
            }
        }
        .accessibilityLabel("大纲")
    }
}

private struct OutlineRow: View {
    let item: OutlineItem
    let indent: Int
    let current: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(item.text)
                .font(.system(size: 13, weight: current ? .semibold : .regular))
                .foregroundStyle(current ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.vertical, 6)
                .padding(.leading, 10 + Double(indent) * 12)
                .padding(.trailing, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(hover ? Color(nsColor: Palette.selection).opacity(0.6) : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(item.text)
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}
