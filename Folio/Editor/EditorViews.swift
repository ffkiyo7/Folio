import AppKit
import SwiftUI

/// The source view in the pane. It stays in the view hierarchy while the page shows, hidden, so the buffer and
/// its undo history live on; hidden, it takes no clicks or drops.
struct EditorHost: NSViewRepresentable {
    let editor: SourceEditor
    let visible: Bool

    func makeNSView(context: Context) -> NSScrollView {
        editor.scrollView.isHidden = !visible
        return editor.scrollView
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.visible = visible
        if visible {
            view.isHidden = false
        } else if !view.isHidden {
            // After the cross-fade.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                if !coordinator.visible { view.isHidden = true }
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var visible = false
    }
}

/// Above the editor: a conflict with the disk, a change on disk waiting (自动刷新 off), a failed save, or a draft
/// left from last time. A glass capsule like the compare bar (Agent board), the way out on the right.
struct EditBanner: View {
    let pane: Pane
    let session: EditSession
    let banner: EditSession.Banner

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.leading, 6)
            Text(message)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            actions
        }
        .buttonStyle(.plain)
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .frame(height: 40)
        .glassEffect(.regular, in: Capsule())
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    private var symbol: String {
        switch banner {
        case .conflict, .failed: "exclamationmark.triangle"
        case .diskChanged: "arrow.triangle.2.circlepath"
        case .draft: "clock.arrow.circlepath"
        }
    }

    private var tint: Color {
        switch banner {
        case .conflict, .failed: Color(nsColor: Palette.warning)
        case .diskChanged: Color(nsColor: Palette.agentChange)
        case .draft: .accentColor
        }
    }

    private var message: String {
        switch banner {
        case .conflict: "磁盘上的版本也改了这一段"
        case .diskChanged: "磁盘上的文件已更新"
        case .failed(let message): "没有存储：" + message
        case .draft: "有上次没有存储的改动"
        }
    }

    @ViewBuilder private var actions: some View {
        switch banner {
        case .conflict:
            diffButton
            BannerButton("用磁盘版本") { pane.useDiskVersion() }
            BannerButton("保留我的", primary: true) { pane.keepMyVersion() }
        case .diskChanged:
            diffButton
            BannerButton("合并", primary: true) { pane.mergeDiskChange() }
        case .failed:
            BannerButton("存储到…") { pane.saveElsewhere() }
            BannerButton("好") { session.dismissFailure() }
        case .draft:
            diffButton
            BannerButton("丢弃") { pane.dropDraft() }
            BannerButton("恢复", primary: true) { pane.restoreDraft() }
        }
    }

    private var diffButton: some View {
        BannerButton(session.showingDiff ? "返回编辑" : "查看差异") { pane.toggleEditDiff() }
    }
}

private struct BannerButton: View {
    let title: String
    var primary = false
    let action: () -> Void

    init(_ title: String, primary: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.primary = primary
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: primary ? .semibold : .regular))
                .foregroundStyle(primary ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .padding(.horizontal, primary ? 14 : 11)
                .frame(height: 28)
                .background(Capsule().fill(primary ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear)))
                .contentShape(Capsule())
        }
    }
}

/// 存储 / 不存储 / 取消, as a sheet on the window (docs/editing-spec.md §2.1).
enum SavePrompt {
    enum Choice { case save, discard, cancel }

    static func ask(_ name: String, in window: NSWindow?, completion: @escaping (Choice) -> Void) {
        let alert = NSAlert()
        alert.messageText = "要存储对「\(name)」所做的更改吗？"
        alert.informativeText = "如果不存储，你的更改会丢失。"
        alert.addButton(withTitle: "存储")
        alert.addButton(withTitle: "取消")
        let discard = alert.addButton(withTitle: "不存储")
        discard.keyEquivalent = "d"
        discard.keyEquivalentModifierMask = [.command]
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            switch response {
            case .alertFirstButtonReturn: completion(.save)
            case .alertThirdButtonReturn: completion(.discard)
            default: completion(.cancel)
            }
        }
        if let window, window.isVisible, window.attachedSheet == nil {
            alert.beginSheetModal(for: window) { response in MainActor.assumeIsolated { handle(response) } }
        } else {
            handle(alert.runModal())
        }
    }

    /// The file was deleted while it was being edited: write it again, or somewhere else.
    enum GoneChoice { case recreate, elsewhere, cancel }

    static func askGone(_ name: String, folderExists: Bool, in window: NSWindow?, completion: @escaping (GoneChoice) -> Void) {
        let alert = NSAlert()
        alert.messageText = "「\(name)」已被删除，要重新创建吗？"
        alert.informativeText = folderExists ? "会在原来的位置重新创建这个文件。" : "它所在的文件夹也不在了，只能存储到别处。"
        if folderExists { alert.addButton(withTitle: "重新创建") }
        alert.addButton(withTitle: "存储到…")
        alert.addButton(withTitle: "取消")
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            let choices: [GoneChoice] = folderExists ? [.recreate, .elsewhere, .cancel] : [.elsewhere, .cancel]
            completion(choices.indices.contains(index) ? choices[index] : .cancel)
        }
        if let window, window.isVisible, window.attachedSheet == nil {
            alert.beginSheetModal(for: window) { response in MainActor.assumeIsolated { handle(response) } }
        } else {
            handle(alert.runModal())
        }
    }
}
