import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Settings › 快捷键 (docs/feature-plan.md §3): every shortcut that can be changed, by group, each with a recorder;
/// changed rows can go back to their default, and all of them at once at the bottom.
struct ShortcutSettings: View {
    private let store = ShortcutStore.shared
    @AppStorage(KeyCombo.storageKey) private var hotKey = KeyCombo.default.rawValue

    var body: some View {
        Form {
            ForEach(ShortcutAction.Group.allCases) { group in
                Section(group.title) {
                    ForEach(group.actions) { action in
                        if action == .summonLauncher {
                            LabeledContent {
                                HStack(spacing: 6) {
                                    HotKeyRecorder()
                                    ResetButton(visible: hotKey != KeyCombo.default.rawValue) { store.reset(action) }
                                }
                            } label: {
                                Text(action.title)
                                Text("在任何 app 里按下，弹出最近打开过的文件夹")
                            }
                        } else {
                            ShortcutRow(action: action)
                        }
                    }
                }
            }
            Section {
                HStack {
                    Spacer()
                    Button("全部恢复默认") { store.resetAll() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ShortcutRow: View {
    let action: ShortcutAction
    private let store = ShortcutStore.shared
    @State private var problem: ShortcutProblem?

    var body: some View {
        LabeledContent {
            HStack(spacing: 6) {
                ShortcutRecorder(action: action, problem: $problem)
                ResetButton(visible: store.isCustomized(action)) { store.reset(action) }
            }
        } label: {
            Text(action.title)
            if let problem {
                Text(problem.message)
                    .foregroundStyle(Color(nsColor: Palette.warning))
            }
        }
    }
}

private struct ResetButton: View {
    let visible: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .opacity(visible ? 1 : 0)
        .disabled(!visible)
        .help("恢复默认")
        .accessibilityLabel("恢复默认")
    }
}

/// Click, then press the new keys: ⌫ turns the shortcut off, ⎋ cancels. Reading keys may be two presses ("gg").
struct ShortcutRecorder: View {
    let action: ShortcutAction
    @Binding var problem: ShortcutProblem?
    private let store = ShortcutStore.shared
    @State private var recording = false
    @State private var monitor: Any?
    /// A reading key's first press, while waiting briefly for a second.
    @State private var first: String?
    @State private var commit: Task<Void, Never>?

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            Text(label)
                .monospacedDigit()
                .frame(minWidth: 96)
        }
        .help(action.group == .reading ? "点按后按下一个或两个键；⌫ 清除，⎋ 取消" : "点按后按下新的快捷键；⌫ 清除，⎋ 取消")
        .onDisappear(perform: stop)
    }

    private var label: String {
        if recording { return first.map { "\($0)…" } ?? "按下快捷键…" }
        return store.shortcut(for: action)?.display ?? "未设置"
    }

    private func start() {
        recording = true
        problem = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { handle(event) }
            return nil
        }
    }

    private func handle(_ event: NSEvent) {
        let plain = event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty
        switch Int(event.keyCode) {
        case kVK_Escape:
            stop()
        case kVK_Delete where plain && first == nil:
            store.set(nil, for: action)
            stop()
        default:
            if action.group == .reading {
                guard let key = Shortcut(readingEvent: event) else { NSSound.beep(); return }
                if let first {
                    finish(Shortcut(first + key.key))
                } else {
                    first = key.key
                    commit = Task {
                        try? await Task.sleep(for: .milliseconds(600))
                        guard !Task.isCancelled, let first else { return }
                        finish(Shortcut(first))
                    }
                }
            } else {
                guard let shortcut = Shortcut(menuEvent: event) else { NSSound.beep(); return }
                finish(shortcut)
            }
        }
    }

    private func finish(_ shortcut: Shortcut) {
        if let found = ShortcutStore.problem(with: shortcut, for: action, assignments: store.assignments,
                                             global: ShortcutStore.globalShortcut) {
            problem = found
            NSSound.beep()
        } else {
            store.set(shortcut, for: action)
        }
        stop()
    }

    private func stop() {
        commit?.cancel()
        commit = nil
        first = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }
}
