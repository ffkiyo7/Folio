import SwiftUI
import UniformTypeIdentifiers

/// The folder header, every openable file newest first, and the filter field at the bottom.
struct FilesSection: View {
    let model: ReaderModel
    let folder: FolderModel
    @Binding var collapsed: Bool
    @State private var filter = ""
    @State private var headerHover = false
    @State private var copied = false
    @State private var copyTask: Task<Void, Never>?
    @FocusState private var filterFocused: Bool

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

    private var header: some View {
        HStack(spacing: 4) {
            Button(action: copyFolderPath) {
                ZStack(alignment: .leading) {
                    Label {
                        Text(folder.name)
                    } icon: {
                        Image(systemName: "folder").frame(width: 18)
                    }
                    .foregroundStyle(.secondary)
                    .opacity(copied ? 0 : 1)
                    Label {
                        Text("已拷贝文件夹路径")
                    } icon: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.tint)
                            .frame(width: 18)
                    }
                    .opacity(copied ? 1 : 0)
                }
                .labelStyle(SidebarHeaderLabelStyle())
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                .padding(.horizontal, 10)
                .contentShape(Rectangle())
                .animation(.easeInOut(duration: 0.22), value: copied)
            }
            .buttonStyle(.plain)
            .help(folder.url.path)
            .accessibilityLabel("拷贝文件夹路径：\(folder.url.path)")

            Button {
                collapsed.toggle()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Hidden until hover, like macOS sidebars; faintly visible while collapsed so the way back is obvious.
            .opacity(headerHover ? 1 : collapsed ? 0.55 : 0)
            .padding(.trailing, 4)
            .accessibilityLabel(collapsed ? "展开文件" : "收起文件")
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 2)
        .onHover { headerHover = $0 }
        .animation(.easeOut(duration: 0.15), value: headerHover)
    }

    private func copyFolderPath() {
        Pasteboard.copy(folder.url.path)
        copyTask?.cancel()
        copied = true
        copyTask = Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            copied = false
        }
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
                LazyVStack(spacing: 1) {
                    ForEach(filtered) { file in
                        FileRow(file: file, current: file.url == model.fileURL, inOtherPane: model.otherOpenFiles.contains(file.url),
                                now: timeline.date, model: model)
                    }
                    if filtered.isEmpty {
                        Text(folder.files.isEmpty ? "没有可以打开的文件" : "没有匹配的文件")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 14)
                    }
                }
                .padding(.horizontal, 8)
            }
        }
        .frame(maxHeight: .infinity)
        .accessibilityLabel("文件夹里的文件")
    }

    // MARK: Filter

    private var filterField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("搜索文件", text: $filter)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($filterFocused)
                .onExitCommand { filter = "" }
                .onSubmit {
                    if let first = filtered.first { model.open(first.url) }
                }
        }
        .padding(.leading, 9)
        .padding(.trailing, 4)
        .frame(height: 26)
        .background(Capsule().fill(Color(nsColor: Palette.fieldFill)))
        .overlay(Capsule().strokeBorder(.tint.opacity(0.45), lineWidth: 2).opacity(filterFocused ? 1 : 0))
        .padding(EdgeInsets(top: 12, leading: 10, bottom: 10, trailing: 10))
        .animation(.easeOut(duration: 0.15), value: filterFocused)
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
    let now: Date
    let model: ReaderModel

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: FileIcons.icon(for: file.url))
                .resizable()
                .frame(width: 16, height: 16)
                .frame(width: 18)
                .overlay(alignment: .leading) {
                    if inOtherPane {
                        Circle()
                            .fill(.tint)
                            .frame(width: 5, height: 5)
                            .offset(x: -8)
                            .accessibilityLabel("已在其他窗格打开")
                    }
                }
            Text(file.name)
                .font(.system(size: 12, weight: current ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(RelativeTime.string(for: file.modified, now: now))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(current ? Color(nsColor: Palette.selection) : .clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { model.open(file.url) }
        .onDrag { dragItem() }
        .contextMenu { menu }
        .help(file.url.path)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(current ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private var menu: some View {
        Button("打开") { model.open(file.url) }
        Button("在分屏中打开") { model.openInNewPane(file.url, at: model.focusedIndex + 1) }
            .disabled(model.panes.count >= ReaderModel.maxPanes && model.pane(showing: file.url) == nil)
        Button("与当前文件对比") { model.compare(with: file.url) }
            .disabled(model.fileURL == nil || file.url == model.fileURL)
        Button("在新窗口中打开") { WindowManager.shared.openInNewWindow(file.url) }
        Divider()
        Button("拷贝路径") {
            Pasteboard.copy(file.url.path)
            model.showCopied("已拷贝路径")
        }
        Button("拷贝文件名") {
            Pasteboard.copy(file.name)
            model.showCopied("已拷贝文件名")
        }
        Divider()
        Button(FileManagerApp.current.revealTitle) { FileManagerApp.current.reveal(file.url) }
    }

    /// The file itself for apps that take files, its absolute path for text fields.
    private func dragItem() -> NSItemProvider {
        let provider = NSItemProvider(object: file.url as NSURL)
        let path = file.url.path
        provider.registerDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier, visibility: .all) { completion in
            completion(Data(path.utf8), nil)
            return nil
        }
        provider.suggestedName = file.name
        return provider
    }
}
