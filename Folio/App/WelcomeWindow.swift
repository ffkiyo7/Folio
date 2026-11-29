import AppKit
import SwiftUI

/// Shown when no file is open (Welcome board): open a file, become the default app, recent files.
final class WelcomeWindowController: NSWindowController, NSWindowDelegate {
    static private(set) var current: WelcomeWindowController?

    static func show() {
        let controller = current ?? WelcomeWindowController()
        current = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    static func close() {
        current?.close()
    }

    private init() {
        let hosting = NSHostingController(rootView: WelcomeView())
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.title = "欢迎使用 Folio"
        window.setContentSize(NSSize(width: 780, height: 500))
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func windowWillClose(_ notification: Notification) {
        Self.current = nil
    }
}

struct WelcomeView: View {
    @AppStorage(AccentOption.storageKey) private var accent: AccentOption = .green
    @Environment(\.colorScheme) private var scheme
    @State private var recents = Recents.files(limit: 12)
    @State private var selection: URL?
    private let defaults = DefaultApps.shared

    var body: some View {
        HStack(spacing: 0) {
            intro
                .frame(width: 360)
            recentList
        }
        .frame(width: 780, height: 500)
        .background(Color(nsColor: Palette.documentBackground))
        .tint(accent.color)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            recents = Recents.files(limit: 12)
        }
    }

    private var intro: some View {
        VStack(spacing: 0) {
            // The app's own icon, so the welcome board shows what the Dock shows. The image has the system's
            // margin around the tile: 128pt gives a tile of about 104pt.
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 128, height: 128)
                .padding(.top, 80)
                .accessibilityHidden(true)
            Text("Folio")
                .font(.system(size: 26, weight: .bold))
                .padding(.top, 10)
                .padding(.bottom, 4)
            Text("版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            VStack(spacing: 8) {
                Button { WindowManager.shared.showOpenPanel() } label: {
                    Label("打开文件…", systemImage: "folder")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(WelcomeButtonStyle(prominent: false))
                Button { SettingsWindow.show() } label: {
                    Label("设置…", systemImage: "gearshape")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(WelcomeButtonStyle(prominent: false))
                if defaults.isDefaultForAll {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.tint)
                        Text("已是默认打开方式")
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(height: 40)
                } else {
                    Button { defaults.makeDefault(FileFamily.allCases) } label: {
                        Label("设为默认打开方式", systemImage: "star")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(WelcomeButtonStyle(prominent: true))
                    Text("双击这些文件时用 Folio 打开：" + FileFamily.summary + "。可在设置里分别更改。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
            }
            .frame(width: 248)
            .padding(.top, 34)
            Spacer(minLength: 0)
        }
    }

    private var recentList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("最近打开")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(EdgeInsets(top: 20, leading: 18, bottom: 8, trailing: 18))
            if recents.isEmpty {
                Text("打开过的文件会出现在这里。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(recents) { file in
                            RecentRow(file: file, selected: selection == file.url)
                                .onHover { if $0 { selection = file.url } }
                                .onTapGesture { WindowManager.shared.open([file.url]) }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                .accessibilityLabel("最近打开的文件")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // A flush panel on the sidebar material, like the reading window's sidebar.
        .background { SidebarMaterial().ignoresSafeArea() }
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color(nsColor: Palette.separator))
                .frame(width: 0.5)
                .ignoresSafeArea()
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.return) {
            if let selection { WindowManager.shared.open([selection]) }
            return .handled
        }
    }

    private func move(_ delta: Int) {
        guard !recents.isEmpty else { return }
        let i = recents.firstIndex { $0.url == selection } ?? (delta > 0 ? -1 : 0)
        selection = recents[(i + delta + recents.count) % recents.count].url
    }
}

private struct RecentRow: View {
    let file: Recents.File
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: FileIcons.icon(for: file.url, size: 28))
                .resizable()
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(file.url.lastPathComponent)
                        .font(.system(size: 13, weight: .medium))
                    if let worktree = Worktree.of(file.url) {
                        Text(worktree.name)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                Text(file.url.deletingLastPathComponent().abbreviatedPath)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(RelativeTime.string(for: file.opened))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color(nsColor: Palette.selection) : .clear)
        )
        .contentShape(Rectangle())
        .help(file.url.abbreviatedPath)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct WelcomeButtonStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background {
                if prominent {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.tint.opacity(scheme == .dark ? 0.24 : 0.14))
                }
            }
            .glassEffect(prominent ? .identity : .regular.interactive(), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}
