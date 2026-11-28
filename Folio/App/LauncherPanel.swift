import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

/// The global shortcut's panel (Launcher board): recently opened folders, each with the file last read in it.
@Observable
final class Launcher {
    var query = "" {
        didSet { if query != oldValue { selection = 0 } }
    }
    var selection = 0
    private(set) var folders: [Recents.Folder] = []

    func reload() {
        folders = Recents.folders(limit: 30)
        query = ""
        selection = 0
    }

    var filtered: [Recents.Folder] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return folders }
        return folders.filter { Fuzzy.match($0.url.lastPathComponent, q) != nil || $0.url.abbreviatedPath.localizedCaseInsensitiveContains(q) }
    }

    func move(_ delta: Int) {
        let n = filtered.count
        guard n > 0 else { return }
        selection = (min(selection, n - 1) + delta + n) % n
    }

    /// The folder's last file when it is still there, else the folder itself.
    func target(of folder: Recents.Folder) -> URL { folder.lastFile ?? folder.url }
}

final class LauncherPanel: NSPanel {
    static let shared = LauncherPanel()

    let launcher = Launcher()
    /// The app that was in front before the panel showed; it gets focus back on cancel.
    private var previousApp: NSRunningApplication?

    private init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                   // Borderless: a titled window draws its own rim around the glass, which reads as a stray outline.
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isMovableByWindowBackground = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        let hosting = NSHostingView(rootView: LauncherView(launcher: launcher, onPick: { [weak self] in self?.pick($0) },
                                                           onOther: { [weak self] in self?.openOther() },
                                                           onClose: { [weak self] in self?.cancel() }))
        hosting.sizingOptions = [.preferredContentSize]
        contentView = hosting
    }

    override var canBecomeKey: Bool { true }

    func toggle() {
        if isVisible { cancel() } else { show() }
    }

    func show() {
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : front
        launcher.reload()
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            layoutIfNeeded()
            let size = contentView?.fittingSize ?? frame.size
            setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.maxY - visible.height * 0.22 - size.height,
                            width: size.width, height: size.height), display: false)
        }
        invalidateShadow() // the shadow follows the rounded glass, not the window rectangle
        NSApp.activate()
        makeKeyAndOrderFront(nil)
    }

    func pick(_ folder: Recents.Folder) {
        previousApp = nil
        orderOut(nil)
        WindowManager.shared.open([launcher.target(of: folder)])
    }

    private func openOther() {
        orderOut(nil)
        let panel = OpenPanels.make()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "打开"
        panel.begin { response in
            OpenPanels.remember(panel)
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { WindowManager.shared.open([url]) }
        }
    }

    func cancel() {
        orderOut(nil)
        previousApp?.activate()
        previousApp = nil
    }

    override func resignKey() {
        super.resignKey()
        if isVisible { orderOut(nil) }
    }

    override func cancelOperation(_ sender: Any?) { cancel() }
}

struct LauncherView: View {
    @Bindable var launcher: Launcher
    let onPick: (Recents.Folder) -> Void
    let onOther: () -> Void
    let onClose: () -> Void
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme
    @AppStorage(AccentOption.storageKey) private var accent: AccentOption = .green

    var body: some View {
        let rows = launcher.filtered
        let selection = min(launcher.selection, max(0, rows.count - 1))
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("筛选最近的文件夹", text: $launcher.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .focused($focused)
                    .onSubmit { if rows.indices.contains(selection) { onPick(rows[selection]) } }
                    .onKeyPress(.downArrow) { launcher.move(1); return .handled }
                    .onKeyPress(.upArrow) { launcher.move(-1); return .handled }
                    .onExitCommand(perform: onClose)
            }
            .padding(.horizontal, 18)
            .frame(height: 52)
            Divider().opacity(0.6)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, folder in
                            row(folder, selected: i == selection)
                                .id(i)
                                .onHover { if $0 { launcher.selection = i } }
                        }
                        if rows.isEmpty {
                            Text(launcher.folders.isEmpty ? "打开过的文件夹会出现在这里" : "没有匹配的文件夹")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 26)
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: 360)
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: launcher.selection) { _, i in proxy.scrollTo(i) }
            }

            Divider().opacity(0.6)
            Button(action: onOther) {
                Label("打开其他文件夹…", systemImage: "folder.badge.plus")
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .frame(height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .frame(width: 600)
        // A plain material, not Liquid Glass: glass draws a light rim along its edge, which read as an outline.
        .background(SidebarMaterial(material: .popover))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .tint(accent.color)
        .onAppear { focused = true }
        .accessibilityLabel("打开最近的文件夹")
    }

    private func row(_ folder: Recents.Folder, selected: Bool) -> some View {
        Button { onPick(folder) } label: {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: folder.url.path))
                    .resizable()
                    .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(FileManager.default.displayName(atPath: folder.url.path))
                        .font(.system(size: 14, weight: .medium))
                        .lineLimit(1)
                    Text(folder.url.abbreviatedPath)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    if let last = folder.lastFile {
                        Text("上次读到 \(last.lastPathComponent)")
                            .font(.system(size: 12))
                            .lineLimit(1)
                    }
                    Text(RelativeTime.string(for: folder.opened))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 48)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? AnyShapeStyle(.tint.opacity(scheme == .dark ? 0.32 : 0.16)) : AnyShapeStyle(.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Settings row control: shows the shortcut; click to record a new one, ⌫ turns it off, ⎋ cancels.
struct HotKeyRecorder: View {
    @AppStorage(KeyCombo.storageKey) private var stored = KeyCombo.default.rawValue
    @State private var recording = false
    @State private var monitor: Any?
    @State private var refused = false

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            Text(recording ? "按下快捷键…" : (KeyCombo(stored)?.display ?? "未设置"))
                .monospacedDigit()
                .frame(minWidth: 96)
        }
        .help(refused ? "这个快捷键已被其他应用占用" : "点按后按下新的快捷键；⌫ 关闭快捷键")
        .foregroundStyle(refused ? AnyShapeStyle(Color(nsColor: Palette.warning)) : AnyShapeStyle(.primary))
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        HotKey.shared.register(nil) // so pressing the current shortcut records it instead of opening the panel
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                switch Int(event.keyCode) {
                case kVK_Escape:
                    stop()
                case kVK_Delete where event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty:
                    stored = ""
                    stop()
                default:
                    guard let combo = KeyCombo(event: event) else { NSSound.beep(); return }
                    stored = combo.rawValue
                    stop()
                }
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        refused = !HotKey.shared.register(KeyCombo(stored))
    }
}
