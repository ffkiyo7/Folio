import SwiftUI

/// Started by FolioMain.
struct FolioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            SettingsView()
        }
        .commands {
            FolioCommands(manager: WindowManager.shared)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var openedAtLaunch = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        AccentOption.removeSystemOverride()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.applyTheme()
        WebViewPool.shared.prewarm()
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        HotKey.shared.handler = { LauncherPanel.shared.toggle() }
        HotKey.shared.registerStored()
        // Files from Finder arrive just after launch; with nothing to open, the welcome window shows.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard !self.openedAtLaunch && !WindowManager.shared.hasWindows else { return }
            if !(Prefs.restoreSession && Session.restore()) {
                WelcomeWindowController.show()
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        openedAtLaunch = true
        WindowManager.shared.open(urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { WelcomeWindowController.show() }
        return true
    }

    /// Quitting with unsaved changes (docs/editing-spec.md §2.1): one file is asked about like a window closing;
    /// several give 查看更改… (each in turn), 取消, or 放弃更改. Quitting by any other way keeps the drafts.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let models = WindowManager.shared.dirtyModels
        let count = models.reduce(0) { $0 + $1.panes.count { $0.isDirty } }
        guard count > 0 else { return .terminateNow }
        if count == 1 {
            review(models) { ok in sender.reply(toApplicationShouldTerminate: ok) }
            return .terminateLater
        }
        let alert = NSAlert()
        alert.messageText = "有 \(count) 个文件的更改没有存储，要在退出前查看这些更改吗？"
        alert.informativeText = "如果不查看，你的所有更改都会丢失。"
        alert.addButton(withTitle: "查看更改…")
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "放弃更改")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            review(models) { ok in sender.reply(toApplicationShouldTerminate: ok) }
            return .terminateLater
        case .alertThirdButtonReturn:
            for model in models { model.discardAll() }
            return .terminateNow
        default:
            return .terminateCancel
        }
    }

    /// Each window's unsaved files in turn; stops at the first 取消.
    private func review(_ models: [ReaderModel], done: @escaping (Bool) -> Void) {
        guard let model = models.first else { return done(true) }
        model.window?.makeKeyAndOrderFront(nil)
        model.confirmClose { ok in
            guard ok else { return done(false) }
            self.review(Array(models.dropFirst()), done: done)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        WindowManager.shared.isTerminating = true
        Session.save()
        // Buffers still unsaved stay as drafts for next time.
        WindowManager.shared.endSessions()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// The menu bar. Shortcuts come from Settings › 快捷键 (ShortcutStore), so changes there apply at once.
struct FolioCommands: Commands {
    let manager: WindowManager
    private let shortcuts = ShortcutStore.shared
    @AppStorage(Prefs.Key.editorFocusMode) private var focusMode = false
    @AppStorage(Prefs.Key.editorTypewriter) private var typewriter = false

    private var model: ReaderModel? { manager.keyModel }

    private func key(_ action: ShortcutAction) -> KeyboardShortcut? { shortcuts.keyboardShortcut(action) }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("打开…") { manager.showOpenPanel() }
                .keyboardShortcut(key(.open))
            Button("打开路径…") { model?.showQuickOpen(.path) }
                .keyboardShortcut(key(.openPath))
                .disabled(model == nil)
            Menu("打开最近使用的文件") {
                let files = RecentsMenu.shared.files
                ForEach(files) { file in
                    Button(RecentsMenu.label(file.url)) { manager.open([file.url]) }
                }
                if !files.isEmpty { Divider() }
                Button("清除菜单") { RecentsMenu.shared.clear() }
                    .disabled(files.isEmpty)
            }
            Button("在分屏中打开…") { model?.showQuickOpen(.split) }
                .keyboardShortcut(key(.openInSplit))
                .disabled(model?.canPickFiles != true)
            Button("与…对比…") { model?.showQuickOpen(.compare) }
                .keyboardShortcut(key(.compare))
                .disabled(model?.canPickFiles != true || model?.content != .text)
        }
        CommandGroup(after: .newItem) {
            Divider()
            Button("在编辑器中打开") { model?.openInEditor() }
                .keyboardShortcut(key(.openInEditor))
                .disabled(model?.fileURL == nil)
            Button(FileManagerApp.current.revealTitle) { model?.reveal() }
                .keyboardShortcut(key(.reveal))
                .disabled(model == nil)
            Divider()
            Button("拷贝路径") { model?.copyPath() }
                .keyboardShortcut(key(.copyPath))
                .disabled(model?.fileURL == nil)
            Button("拷贝文件名") { model?.copyFileName() }
                .keyboardShortcut(key(.copyFileName))
                .disabled(model?.fileURL == nil)
            Button("拷贝所在文件夹的路径") { model?.copyFolderPath() }
                .keyboardShortcut(key(.copyFolderPath))
                .disabled(model == nil)
        }
        CommandGroup(replacing: .saveItem) {
            Button("存储") { model?.save() }
                .keyboardShortcut(key(.save))
                .disabled(model?.focused.session == nil)
            // ⌘W closes the focused pane while a window has several, else the window.
            Button((model?.panes.count ?? 1) > 1 && NSApp.keyWindow === model?.window ? "关闭窗格" : "关闭") {
                if let window = NSApp.keyWindow, let reader = window.windowController as? ReaderWindowController {
                    reader.model.closeFocusedPaneOrWindow()
                } else {
                    NSApp.keyWindow?.performClose(nil)
                }
            }
            .keyboardShortcut(key(.closePane))
        }
        CommandGroup(after: .pasteboard) {
            Button("拷贝为 Markdown") { model?.copySelectionAsMarkdown() }
                .keyboardShortcut(key(.copyMarkdown))
                .disabled(model?.kind.isMarkdown != true)
            Button("拷贝全文为富文本") { model?.copyAllAsRichText() }
                .keyboardShortcut(key(.copyRichText))
                .disabled(model?.content != .text)
        }
        CommandGroup(replacing: .printItem) {}
        CommandGroup(replacing: .textEditing) {
            Button("查找…") { model?.find() }
                .keyboardShortcut(key(.find))
                .disabled(model?.content != .text)
            Button("查找下一个") { model?.findStep(1) }
                .keyboardShortcut(key(.findNext))
                .disabled(model?.content != .text)
            Button("查找上一个") { model?.findStep(-1) }
                .keyboardShortcut(key(.findPrevious))
                .disabled(model?.content != .text)
        }
        CommandMenu("前往") {
            Button("快速跳转…") { model?.showQuickOpen() }
                .keyboardShortcut(key(.quickOpen))
                .disabled(model?.folder == nil)
            Button("在文件夹中搜索…") { model?.toggleFolderSearch() }
                .keyboardShortcut(key(.folderSearch))
                .disabled(model?.folder == nil)
            Divider()
            Button("聚焦左边的窗格") { model?.focusNeighbor(-1) }
                .keyboardShortcut(key(.focusLeft))
                .disabled((model?.focusedIndex ?? 0) == 0)
            Button("聚焦右边的窗格") { model?.focusNeighbor(1) }
                .keyboardShortcut(key(.focusRight))
                .disabled(model.map { $0.focusedIndex >= $0.panes.count - 1 } ?? true)
        }
        CommandGroup(before: .windowList) {
            Button("欢迎使用 Folio") { WelcomeWindowController.show() }
                .keyboardShortcut(key(.welcome))
            Divider()
        }
        CommandGroup(before: .sidebar) {
            Button(model?.sidebarVisible == false ? "显示边栏" : "隐藏边栏") { model?.toggleSidebar() }
                .keyboardShortcut(key(.toggleSidebar))
                .disabled(model == nil)
            Button(model?.inspectorVisible == true ? "隐藏右侧栏" : "显示右侧栏") { model?.toggleInspector() }
                .keyboardShortcut(key(.inspector))
                .disabled(model == nil)
            Button(model?.isShowing(.timeline) == true ? "收起时间线" : "时间线") { model?.toggleTimeline() }
                .keyboardShortcut(key(.timeline))
                .disabled(model == nil)
            Button(model?.notesVisible == true ? "收起批注" : "显示批注") { model?.toggleNotes() }
                .keyboardShortcut(key(.annotations))
                .disabled(model?.fileURL == nil)
            Button(model?.reviewMode == true ? "退出修订模式" : "修订模式") { model?.toggleReviewMode() }
                .keyboardShortcut(key(.reviewMode))
                .disabled(model?.focused.comments.available != true)
            Button(model?.markDifferences == true ? "不再标出差异" : "标出差异") {
                if let model { model.setMarkDifferences(!model.markDifferences) }
            }
            .keyboardShortcut(key(.markDifferences))
            .disabled(model?.panes.count != 2)
            Divider()
            Button("重新载入") { model?.reload() }
                .keyboardShortcut(key(.reload))
                .disabled(model?.fileURL == nil)
            Button(model?.showSource == true ? "完成编辑" : "编辑") { model?.toggleSource() }
                .keyboardShortcut(key(.toggleSource))
                .disabled(model?.focused.canEdit != true)
            Toggle("专注模式", isOn: $focusMode)
            Toggle("打字机滚动", isOn: $typewriter)
            Divider()
        }
        CommandMenu("格式") {
            Button("粗体") { model?.formatBold() }
                .keyboardShortcut(key(.bold))
                .disabled(model?.focused.showsEditor != true || model?.kind.isMarkdown != true)
            Button("斜体") { model?.formatItalic() }
                .keyboardShortcut(key(.italic))
                .disabled(model?.focused.showsEditor != true || model?.kind.isMarkdown != true)
            Button("链接") { model?.formatLink() }
                .keyboardShortcut(key(.link))
                .disabled(model?.focused.showsEditor != true || model?.kind.isMarkdown != true)
            Divider()
            Button("评论…") { model?.focused.commentOnSelection() }
                .keyboardShortcut(key(.comment))
                .disabled(model?.focused.comments.available != true)
            Button("拷贝待处理评论给 Agent") { model?.focused.comments.copyPrompt() }
                .disabled(model?.focused.comments.available != true || model?.focused.comments.open.isEmpty != false)
            Button("在仓库里添加评论约定…") {
                if let model, let url = model.fileURL { CommentConvention.offer(for: url, in: model.window) }
            }
            .disabled(model?.focused.comments.available != true)
        }
    }
}
