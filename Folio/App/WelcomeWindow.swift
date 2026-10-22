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
                .padding(8)
                .padding(.leading, -8)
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
            AppIconView(accent: accent.color)
                .frame(width: 104, height: 104)
                .padding(.top, 92)
            Text("Folio")
                .font(.system(size: 26, weight: .bold))
                .padding(.top, 22)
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
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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
            Image(nsImage: FileIcons.icon(for: file.url))
                .resizable()
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.url.lastPathComponent)
                    .font(.system(size: 13, weight: .medium))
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

/// Folio's mark: a page with a heading line on an accent tile (Welcome board).
struct AppIconView: View {
    var accent: Color

    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width / 104
            ZStack {
                RoundedRectangle(cornerRadius: 24 * s, style: .continuous)
                    .fill(LinearGradient(colors: [accent.opacity(0.55), accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: accent.opacity(0.35), radius: 13 * s, y: 10 * s)
                UnevenRoundedRectangle(topLeadingRadius: 6 * s, bottomLeadingRadius: 6 * s, bottomTrailingRadius: 6 * s,
                                       topTrailingRadius: 14 * s, style: .continuous)
                    .fill(.white.opacity(0.96))
                    .frame(width: 48 * s, height: 62 * s)
                    .shadow(color: .black.opacity(0.12), radius: 3 * s, y: 2 * s)
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 4.5 * s) {
                            Capsule().fill(accent).frame(width: 22 * s, height: 3 * s)
                                .padding(.bottom, 2.5 * s)
                            ForEach(Array([30.0, 26, 30, 18].enumerated()), id: \.offset) { _, w in
                                Capsule().fill(.black.opacity(0.18)).frame(width: w * s, height: 2.5 * s)
                            }
                        }
                        .padding(.leading, 9 * s)
                        .padding(.top, 15 * s)
                    }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
