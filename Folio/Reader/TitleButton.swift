import AppKit
import SwiftUI

/// File name over its folder path; clicking opens the path menu (copy path, reveal, folder hierarchy).
/// The path line swaps to "刚刚更新" or a copy confirmation for a few seconds.
struct TitleButton: View {
    let model: ReaderModel
    @State private var menuOpen = false
    @State private var anchor = MenuAnchor()

    var body: some View {
        Button(action: showMenu) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.title)
                    .font(.system(size: 13, weight: .bold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 260, alignment: .leading)
                NoticeLine(model: model)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(menuOpen ? Color(nsColor: Palette.selection) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(MenuAnchorView(anchor: anchor))
        .accessibilityLabel(model.title)
        .accessibilityHint("文件路径菜单")
    }

    private func showMenu() {
        guard let view = anchor.view, model.fileURL != nil || model.folder != nil else { return }
        let menu = PathMenu.make(for: model)
        menuOpen = true
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -6), in: view)
        menuOpen = false
    }
}

private struct NoticeLine: View {
    let model: ReaderModel
    /// Word counts while the pointer is over the line (docs/editing-spec.md §1.1).
    @State private var counts: String?

    var body: some View {
        let path = model.notice == .path
        let docAgent = model.focused.comments.docWorking.first
        let showWorking = path && counts == nil && docAgent != nil
        ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                Text(model.subtitlePlace)
                    .truncationMode(.middle)
                if let extras = model.subtitleExtras {
                    Text(" · " + extras).fixedSize()
                }
            }
            .foregroundStyle(.secondary)
            .opacity(path && counts == nil && !showWorking ? 1 : 0)
            if let docAgent {
                HStack(spacing: 5) {
                    BreathingDot(color: CommentAvatars.Brand.match(docAgent.agent).color, size: 6)
                    Text("\(CommentAvatars.displayName(docAgent.agent)) 正在处理…")
                        .foregroundStyle(.secondary)
                }
                .opacity(showWorking ? 1 : 0)
            }
            Text(counts ?? "")
                .foregroundStyle(.secondary)
                .opacity(path && counts != nil ? 1 : 0)
            HStack(spacing: 4) {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tint)
                Text("已保存")
            }
            .opacity(model.notice == .saved ? 1 : 0)
            .offset(y: model.notice == .saved ? 0 : 4)
            HStack(spacing: 5) {
                Circle().fill(Color(nsColor: Palette.agentChange)).frame(width: 6, height: 6)
                Text("已合并外部改动")
            }
            .opacity(model.notice == .merged ? 1 : 0)
            .offset(y: model.notice == .merged ? 0 : 4)
            HStack(spacing: 5) {
                Circle().fill(.tint).frame(width: 6, height: 6)
                Text("刚刚更新")
            }
            .opacity(model.notice == .updated ? 1 : 0)
            .offset(y: model.notice == .updated ? 0 : 4)
            HStack(spacing: 4) {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tint)
                Text(model.copiedLabel)
            }
            .opacity(model.notice == .copied ? 1 : 0)
            .offset(y: model.notice == .copied ? 0 : 4)
        }
        .font(.system(size: 11))
        .lineLimit(1)
        // Long paths are cut in the middle so both the start (~/…) and the folder name stay readable.
        .frame(maxWidth: 260, alignment: .leading)
        .frame(height: 14, alignment: .leading)
        .animation(.easeInOut(duration: 0.26), value: model.notice)
        .animation(.easeInOut(duration: 0.18), value: counts)
        .onHover { inside in counts = inside ? model.countsLine : nil }
    }
}

enum PathMenu {
    static func make(for model: ReaderModel) -> NSMenu {
        let menu = NSMenu()
        let fm = FileManagerApp.current
        if model.fileURL != nil {
            menu.addItem(ActionMenuItem("拷贝路径", shortcut: .copyPath, image: .symbol("doc.on.doc")) { model.copyPath() })
            menu.addItem(ActionMenuItem("拷贝文件名", shortcut: .copyFileName, image: .symbol("doc")) { model.copyFileName() })
        }
        menu.addItem(ActionMenuItem("拷贝所在文件夹的路径", shortcut: .copyFolderPath, image: .symbol("folder")) { model.copyFolderPath() })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(fm.revealTitle, shortcut: .reveal, image: fm.icon) { model.reveal() })

        // Folder hierarchy, nearest first, up to the home folder (or the volume root outside it).
        var folder = model.fileURL?.deletingLastPathComponent() ?? model.folder?.url
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        var rows: [URL] = []
        while let current = folder?.standardizedFileURL {
            rows.append(current)
            if current == home || current.path == "/" { break }
            folder = current.deletingLastPathComponent()
        }
        if !rows.isEmpty { menu.addItem(.separator()) }
        for url in rows {
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 16, height: 16)
            let name = FileManager.default.displayName(atPath: url.path)
            menu.addItem(ActionMenuItem(name, image: icon) { fm.open(folder: url) })
        }
        return menu
    }
}

/// Gives SwiftUI content an NSView to pop an NSMenu from.
final class MenuAnchor {
    weak var view: NSView?
}

struct MenuAnchorView: NSViewRepresentable {
    let anchor: MenuAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        anchor.view = nsView
    }
}
