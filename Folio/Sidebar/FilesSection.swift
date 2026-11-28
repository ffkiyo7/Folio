import SwiftUI

/// The folder header, every openable file newest first, and the filter field at the bottom.
struct FilesSection: View {
    let model: ReaderModel
    let folder: FolderModel
    @Binding var collapsed: Bool
    @State private var filter = ""
    @State private var headerHover = false
    @FocusState private var filterFocused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            header
            if !collapsed {
                list
                    .transition(.opacity)
                filterField
                    .transition(.opacity)
            }
        }
    }

    // MARK: Header

    /// The folder's name; a click anywhere on it collapses or expands the list.
    private var header: some View {
        HStack(spacing: 4) {
            Label {
                Text(folder.name)
            } icon: {
                Image(systemName: "folder").frame(width: 18)
            }
            .labelStyle(SidebarHeaderLabelStyle())
            .foregroundStyle(.secondary)
            .font(.system(size: 13, weight: .bold))
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
            .padding(.leading, 4)

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .rotationEffect(.degrees(collapsed ? 0 : 90))
                .foregroundStyle(.tertiary)
                .frame(width: 24, height: 20)
                // Hidden until hover, like macOS sidebars; faintly visible while collapsed so the way back is obvious.
                .opacity(headerHover ? 1 : collapsed ? 0.55 : 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { collapsed.toggle() }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 2)
        .onHover { headerHover = $0 }
        .animation(.easeOut(duration: 0.15), value: headerHover)
        .help(folder.url.path)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(folder.name)
        .accessibilityValue(collapsed ? "已收起" : "已展开")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { collapsed.toggle() }
    }

    // MARK: List

    private var filtered: [FolderFile] {
        let q = filter.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return folder.files }
        return folder.files.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    private var list: some View {
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(filtered) { file in
                        FileRow(file: file, current: file.url == model.fileURL, inOtherPane: model.otherOpenFiles.contains(file.url),
                                dirty: model.unsavedFiles.contains(file.url), now: timeline.date, model: model)
                    }
                    if filtered.isEmpty {
                        Text(folder.files.isEmpty ? "没有可以打开的文件" : "没有匹配的文件")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 14)
                    }
                }
                .padding(.horizontal, 10)
            }
        }
        .frame(maxHeight: .infinity)
        .accessibilityLabel("文件夹里的文件")
    }

    // MARK: Filter

    private var filterField: some View {
        HStack(spacing: 2) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 16)
            TextField("搜索文件", text: $filter)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .focused($filterFocused)
                .onExitCommand { filter = "" }
                .onSubmit {
                    if let first = filtered.first { model.open(first.url) }
                }
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(Capsule().fill(Color(nsColor: .textBackgroundColor).opacity(scheme == .dark ? 0.12 : 1)))
        .overlay(Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 1))
        .focusRing(filterFocused)
        .padding(EdgeInsets(top: 12, leading: 10, bottom: 10, trailing: 10))
    }
}

private struct SidebarHeaderLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            configuration.title
        }
    }
}

private struct FileRow: View {
    let file: FolderFile
    let current: Bool
    /// Open in another pane of the window: a dot before the icon.
    let inOtherPane: Bool
    /// Has unsaved changes in a pane: a dot before the time.
    let dirty: Bool
    let now: Date
    let model: ReaderModel
    @State private var dragging = false

    var body: some View {
        HStack(spacing: 4) {
            Image(nsImage: FileIcons.icon(for: file.url, size: 16))
                .resizable()
                .frame(width: 16, height: 16)
                .frame(width: 24)
                .overlay(alignment: .leading) {
                    if inOtherPane {
                        Circle()
                            .fill(.tint)
                            .frame(width: 5, height: 5)
                            .offset(x: -2)
                            .accessibilityLabel("已在其他窗格打开")
                    }
                }
            Text(file.name)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            if dirty {
                Circle()
                    .fill(.secondary)
                    .frame(width: 6, height: 6)
                    .padding(.horizontal, 2)
                    .accessibilityLabel("未存储")
            }
            Text(RelativeTime.string(for: file.modified, now: now))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.leading, 4)
        .padding(.trailing, 6)
        .frame(height: 32)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(current ? Color(nsColor: Palette.selection) : .clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { model.open(file.url) }
        .gesture(DragGesture(minimumDistance: 3).onChanged { _ in
            guard !dragging else { return }
            // AppKit runs the drag from here on; SwiftUI won't see the mouse come up.
            dragging = FileDrag.begin(file.url) { dragging = false }
        })
        .contextMenu { menu }
        .help(file.url.path)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(current ? [.isButton, .isSelected] : .isButton)
    }

    /// With the shortcuts of the same commands for the open file (Settings › 快捷键); pressed while the menu is open
    /// they act on this file.
    @ViewBuilder private var menu: some View {
        let keys = ShortcutStore.shared
        Button("打开") { model.open(file.url) }
        Button("在分屏中打开") { model.openInNewPane(file.url, at: model.focusedIndex + 1) }
            .keyboardShortcut(keys.keyboardShortcut(.openInSplit))
            .disabled(model.panes.count >= ReaderModel.maxPanes && model.pane(showing: file.url) == nil)
        Button("与当前文件对比") { model.compare(with: file.url) }
            .keyboardShortcut(keys.keyboardShortcut(.compare))
            .disabled(model.fileURL == nil || file.url == model.fileURL)
        Button("在新窗口中打开") { WindowManager.shared.openInNewWindow(file.url) }
        Divider()
        Button("拷贝路径") {
            Pasteboard.copy(file.url.path)
            model.showCopied("已拷贝路径")
        }
        .keyboardShortcut(keys.keyboardShortcut(.copyPath))
        Button("拷贝文件名") {
            Pasteboard.copy(file.name)
            model.showCopied("已拷贝文件名")
        }
        .keyboardShortcut(keys.keyboardShortcut(.copyFileName))
        Divider()
        Button(FileManagerApp.current.revealTitle) { FileManagerApp.current.reveal(file.url) }
            .keyboardShortcut(keys.keyboardShortcut(.reveal))
    }

}

/// A file dragged out of the sidebar: the file itself for apps that take files, its absolute path for text fields.
/// Started in AppKit rather than with SwiftUI's onDrag to choose the operations: other apps get a copy, as from
/// Finder; Folio's windows take it as a generic drop, which draws no + badge on the pointer (ReaderWindow).
final class FileDrag: NSObject, NSDraggingSource {
    /// The drag under way; AppKit doesn't keep its source alive.
    private static var current: FileDrag?
    private let ended: () -> Void

    private init(ended: @escaping () -> Void) {
        self.ended = ended
    }

    /// From a mouse drag over a row; false when there is no such event to start from.
    static func begin(_ url: URL, ended: @escaping () -> Void) -> Bool {
        guard let event = NSApp.currentEvent, event.type == .leftMouseDragged,
              let view = event.window?.contentView else { return false }
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        item.setString(url.path, forType: .string)
        let dragged = NSDraggingItem(pasteboardWriter: item)
        let image = chip(for: url, appearance: view.effectiveAppearance, scale: Double(event.window?.backingScaleFactor ?? 2))
        // Above and to the right of the pointer, leaving room below it for the window's + badge (DropBadge).
        let pointer = view.convert(event.locationInWindow, from: nil)
        let origin = CGPoint(x: pointer.x - 8, y: view.isFlipped ? pointer.y - 6 - image.size.height : pointer.y + 6)
        dragged.setDraggingFrame(CGRect(origin: origin, size: image.size), contents: image)
        let source = FileDrag(ended: ended)
        current = source
        view.beginDraggingSession(with: [dragged], event: event, source: source)
        return true
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.generic, .copy] : .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        ended()
        if Self.current === self { Self.current = nil }
    }

    /// The file's icon and name on a capsule.
    private static func chip(for url: URL, appearance: NSAppearance, scale: Double) -> NSImage {
        let label = HStack(spacing: 6) {
            Image(nsImage: FileIcons.icon(for: url, size: 16))
                .resizable()
                .frame(width: 16, height: 16)
            Text(url.lastPathComponent)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Capsule().fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(Capsule().strokeBorder(Color(nsColor: Palette.separator), lineWidth: 0.5))
        .environment(\.colorScheme, appearance.isDark ? .dark : .light)
        let renderer = ImageRenderer(content: label)
        renderer.scale = scale
        return renderer.nsImage ?? NSWorkspace.shared.icon(forFile: url.path)
    }
}
