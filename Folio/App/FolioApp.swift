import SwiftUI

@main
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

    func applicationWillTerminate(_ notification: Notification) {
        WindowManager.shared.isTerminating = true
        Session.save()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

struct FolioCommands: Commands {
    let manager: WindowManager

    private var model: ReaderModel? { manager.keyModel }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("打开…") { manager.showOpenPanel() }
                .keyboardShortcut("o")
        }
        CommandGroup(after: .newItem) {
            Divider()
            Button("在编辑器中打开") { model?.openInEditor() }
                .keyboardShortcut("e")
                .disabled(model?.fileURL == nil)
            Button(FileManagerApp.current.revealTitle) { model?.reveal() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model == nil)
            Divider()
            Button("拷贝路径") { model?.copyPath() }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(model?.fileURL == nil)
            Button("拷贝文件名") { model?.copyFileName() }
                .disabled(model?.fileURL == nil)
            Button("拷贝所在文件夹的路径") { model?.copyFolderPath() }
                .disabled(model == nil)
        }
        CommandGroup(after: .pasteboard) {
            Button("拷贝为 Markdown") { model?.copySelectionAsMarkdown() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(model?.kind.isMarkdown != true)
            Button("拷贝全文为富文本") { model?.copyAllAsRichText() }
                .disabled(model?.content != .text)
        }
        CommandGroup(replacing: .printItem) {}
        CommandGroup(replacing: .textEditing) {
            Button("查找…") { model?.search.open() }
                .keyboardShortcut("f")
                .disabled(model?.content != .text)
            Button("查找下一个") { model?.search.step(1) }
                .keyboardShortcut("g")
                .disabled(model?.content != .text)
            Button("查找上一个") { model?.search.step(-1) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(model?.content != .text)
        }
        CommandMenu("前往") {
            Button("快速跳转…") { model?.showQuickOpen() }
                .keyboardShortcut("p")
                .disabled(model?.folder == nil)
            Button("在文件夹中搜索…") { model?.toggleFolderSearch() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(model?.folder == nil)
        }
        CommandGroup(before: .windowList) {
            Button("欢迎使用 Folio") { WelcomeWindowController.show() }
                .keyboardShortcut("1", modifiers: [.command, .shift])
            Divider()
        }
        CommandGroup(before: .sidebar) {
            Button(model?.sidebarVisible == false ? "显示边栏" : "隐藏边栏") { model?.toggleSidebar() }
                .keyboardShortcut("s", modifiers: [.control, .command])
                .disabled(model == nil)
            Divider()
            Button("重新载入") { model?.reload() }
                .keyboardShortcut("r")
                .disabled(model?.fileURL == nil)
            Button(model?.showSource == true ? "显示渲染结果" : "显示源码") { model?.toggleSource() }
                .keyboardShortcut("u")
                .disabled(model?.kind.isMarkdown != true)
            Divider()
        }
    }
}
