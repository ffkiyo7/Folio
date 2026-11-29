import SwiftUI

/// Centered message for files that have nothing to render (States board).
struct StateMessage: View {
    let symbol: String
    let title: String
    let message: String
    var action: (String, () -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.secondary)
                .frame(width: 56, height: 56)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .padding(.top, 16)
            Text(message)
                .font(.system(size: 13))
                .lineSpacing(3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)
            if let action {
                Button(action.0, action: action.1)
                    .buttonStyle(.glass)
                    .controlSize(.regular)
                    .padding(.top, 18)
            }
        }
        .frame(maxWidth: 360)
        .padding(.horizontal, 48)
        .padding(.bottom, 56)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shown above the last content when the file was moved, renamed or deleted.
struct GoneBanner: View {
    let pane: Pane
    let model: ReaderModel

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color(nsColor: Palette.warning))
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("文件已不在原来的位置")
                    .font(.system(size: 13, weight: .semibold))
                Text("可能被移动、重命名或删除。下面是最后一次读到的内容。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("查找文件…") { findFile() }
                        .buttonStyle(.glass)
                    Button(model.panes.count > 1 ? "关闭窗格" : "关闭窗口") {
                        if model.panes.count > 1 { model.closePane(pane) } else { model.window?.performClose(nil) }
                    }
                    .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                }
                .controlSize(.small)
                .padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func findFile() {
        let panel = OpenPanels.make()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.directoryURL = pane.fileURL?.deletingLastPathComponent()
        panel.nameFieldStringValue = pane.fileURL?.lastPathComponent ?? ""
        guard let window = model.window else { return }
        panel.beginSheetModal(for: window) { response in
            OpenPanels.remember(panel)
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { model.open(url, in: pane) }
        }
    }
}
