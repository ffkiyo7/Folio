import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings board: 通用 (default apps, the command line tool, reading, file updates), 外观 (theme, accent, body
/// text) and 快捷键 (ShortcutSettings).
struct SettingsView: View {
    /// Both tabs share one size: 外观's full height. 通用 is longer and scrolls.
    static let size = CGSize(width: 560, height: 600)

    @AppStorage(AccentOption.storageKey) private var accent: AccentOption = .green

    var body: some View {
        TabView {
            Tab("通用", systemImage: "gearshape") {
                GeneralSettings()
            }
            Tab("外观", systemImage: "paintpalette") {
                AppearanceSettings()
            }
            Tab("快捷键", systemImage: "keyboard") {
                ShortcutSettings()
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .tint(accent.color)
    }
}

private struct GeneralSettings: View {
    private let defaults = DefaultApps.shared
    @AppStorage(Prefs.Key.restoreSession) private var restoreSession = true
    @AppStorage(Prefs.Key.autoCopy) private var autoCopy = false
    @AppStorage(Prefs.Key.autoReload) private var autoReload = true
    @AppStorage(Prefs.Key.reloadNotice) private var reloadNotice = true
    @AppStorage(Prefs.Key.afterReload) private var afterReload: Prefs.AfterReload = .keep
    @AppStorage(Prefs.Key.linkTarget) private var linkTarget: Prefs.LinkTarget = .current
    @AppStorage(Prefs.Key.fileManager) private var fileManager = FileManagerApp.current.id
    @AppStorage(ExternalEditor.storageKey) private var editor = ExternalEditor.currentID ?? ""
    @AppStorage(Prefs.Key.editorAutosave) private var autosave = false
    @AppStorage(Prefs.Key.editorLineNumbers) private var lineNumbers = true
    @AppStorage(Prefs.Key.editorSpellCheck) private var spellCheck = false
    @AppStorage(Prefs.Key.editorAlignTables) private var alignTables = true
    @AppStorage(Prefs.Key.commentAuthor) private var commentAuthor = ""
    @AppStorage(Prefs.Key.commentPromptLanguage) private var commentPromptLanguage: Prefs.CommentPromptLanguage = .zhHans
    @State private var editors = ExternalEditor.choices

    var body: some View {
        Form {
            Section("启动") {
                Picker(selection: $restoreSession) {
                    Text("上次的窗口").tag(true)
                    Text("欢迎页").tag(false)
                } label: {
                    Text("启动时显示")
                    Text(restoreSession ? "回到上次的窗口、文件、滚动位置和分屏" : "显示欢迎页和最近打开的文件")
                }
            }

            Section("默认打开方式") {
                ForEach(FileFamily.allCases) { family in
                    LabeledContent {
                        if defaults.defaults.contains(family) {
                            Label("Folio", systemImage: "checkmark")
                                .labelStyle(CheckLabelStyle())
                                .foregroundStyle(.secondary)
                        } else {
                            Button("设为默认") { defaults.makeDefault([family]) }
                        }
                    } label: {
                        Text(family.label)
                        Text(family.extensionsLabel)
                    }
                }
            }

            CommandLineSettings()

            Section("阅读") {
                Picker("文件管理器", selection: $fileManager) {
                    ForEach(FileManagerApp.available) { app in
                        Text(app.name).tag(app.id)
                    }
                }
                Picker("外部编辑器", selection: $editor) {
                    ForEach(editors) { choice in
                        Label { Text(choice.name) } icon: { Image(nsImage: choice.icon) }
                            .tag(choice.id)
                    }
                    Divider()
                    Text("其他…").tag("__other")
                }
                .onChange(of: editor) { old, new in
                    if new == "__other" { chooseEditor(fallback: old) }
                }
                Picker("点按文档里的 .md 链接时", selection: $linkTarget) {
                    ForEach(Prefs.LinkTarget.allCases) { Text($0.label).tag($0) }
                }
                Toggle(isOn: $autoCopy) {
                    Text("选中文字后自动拷贝")
                    Text("用鼠标选中文档里的文字后，像 ⌘C 一样拷贝")
                }
            }

            Section("文件更新") {
                Toggle(isOn: $autoReload) {
                    Text("文件改动时自动刷新")
                    Text("其他应用写入文件后立即重新渲染")
                }
                if autoReload {
                    Picker("刷新后", selection: $afterReload) {
                        ForEach(Prefs.AfterReload.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Toggle("刷新时显示提示", isOn: $reloadNotice)
                }
            }

            Section("编辑") {
                Toggle(isOn: $autosave) {
                    Text("自动存储")
                    Text("停止输入 2 秒后存储")
                }
                Toggle("显示行号", isOn: $lineNumbers)
                Toggle(isOn: $spellCheck) {
                    Text("检查拼写")
                    Text("不检查代码、路径和中文")
                }
                Toggle("离开表格时对齐列", isOn: $alignTables)
                TextField("评论署名", text: $commentAuthor, prompt: Text(Prefs.commentAuthor))
                Picker("拷贝给 Agent 的指令语言", selection: $commentPromptLanguage) {
                    ForEach(Prefs.CommentPromptLanguage.allCases) { Text($0.label).tag($0) }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func chooseEditor(fallback: String) {
        editor = fallback
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = "选择"
        panel.begin { response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
                editor = id
                editors = ExternalEditor.choices
            }
        }
    }
}

/// The global shortcut that used to sit here is in 快捷键 now.
private struct CommandLineSettings: View {
    private let tool = CommandLineTool.shared

    var body: some View {
        Section("命令行") {
            LabeledContent {
                if tool.isInstalled {
                    Label("已安装", systemImage: "checkmark")
                        .labelStyle(CheckLabelStyle())
                        .foregroundStyle(.secondary)
                        .help(CommandLineTool.defaultLink.path)
                } else {
                    Button("安装 folio 命令") { tool.install() }
                }
            } label: {
                Text("命令行工具")
                Text("folio .　folio README.md")
                    .font(.system(size: 11, design: .monospaced))
                if let error = tool.lastError {
                    Text(error).foregroundStyle(Color(nsColor: Palette.warning))
                }
            }
        }
        .onAppear { tool.refresh() }
    }
}

private struct AppearanceSettings: View {
    @AppStorage(Prefs.Key.theme) private var theme: Prefs.Theme = .system
    @AppStorage(AccentOption.storageKey) private var accent: AccentOption = .green
    @AppStorage(Prefs.Key.documentAccent) private var documentAccent = ""
    @AppStorage(Prefs.Key.windowOpacity) private var opacity: Double = 100
    @AppStorage(Prefs.Key.bodyFont) private var bodyFont: Prefs.BodyFont = .sans
    @AppStorage(Prefs.Key.fontSize) private var fontSize: Double = 15
    @AppStorage(Prefs.Key.lineWidth) private var lineWidth: Prefs.LineWidth = .medium

    var body: some View {
        Form {
            Section {
                Picker("外观", selection: $theme) {
                    ForEach(Prefs.Theme.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent {
                    HStack(spacing: 10) {
                        ForEach(AccentOption.allCases) { option in
                            Swatch(option: option, selected: option == accent) { accent = option }
                        }
                    }
                } label: {
                    Text("应用强调色")
                    Text("Folio 的按钮、选中项和高亮")
                }
                Picker(selection: $documentAccent) {
                    Label { Text("跟随应用强调色") } icon: { Image(nsImage: accent.swatch) }
                        .tag("")
                    Divider()
                    ForEach(AccentOption.allCases.filter { $0 != .system }) { option in
                        Label { Text(option.label) } icon: { Image(nsImage: option.swatch) }
                            .tag(option.rawValue)
                    }
                } label: {
                    Text("文档强调色")
                    Text("文档里的链接、搜索高亮和选中文字")
                }
                LabeledContent {
                    HStack {
                        Slider(value: $opacity, in: 40...100, step: 5)
                            .frame(width: 180)
                            .accessibilityLabel("阅读区透明度")
                        Text("\(Int(opacity))%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("阅读区透明度")
                        // Only while the value differs from the default.
                        if opacity != 100 {
                            Button { opacity = 100 } label: {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("恢复默认（100%）")
                            .accessibilityLabel("恢复默认透明度")
                        }
                    }
                }
            }

            Section("正文") {
                Picker("字体", selection: $bodyFont) {
                    ForEach(Prefs.BodyFont.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("字号") {
                    HStack(spacing: 8) {
                        Text("A").font(.system(size: 11))
                        Slider(value: $fontSize, in: 13...20, step: 1)
                            .frame(width: 180)
                            .accessibilityLabel("字号")
                            .accessibilityValue("\(Int(fontSize)) 点")
                        Text("A").font(.system(size: 17))
                    }
                    .foregroundStyle(.secondary)
                }
                Picker("行宽", selection: $lineWidth) {
                    ForEach(Prefs.LineWidth.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            Section("预览") {
                BodyPreview(font: bodyFont, size: fontSize, width: lineWidth)
            }
        }
        .formStyle(.grouped)
        .onChange(of: theme) { Prefs.applyTheme() }
    }
}

private struct Swatch: View {
    let option: AccentOption
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(option == .system
                      ? AnyShapeStyle(AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .red], center: .center))
                      : AnyShapeStyle(option.color))
                .frame(width: 18, height: 18)
                .overlay(Circle().strokeBorder(.black.opacity(0.15), lineWidth: 0.5))
                .padding(3)
                .overlay(Circle().strokeBorder(selected ? option.color : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .help(option.label)
        .accessibilityLabel(option.label)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A few lines in the chosen body font, size and measure (the measure scaled to fit the window).
private struct BodyPreview: View {
    let font: Prefs.BodyFont
    let size: Double
    let width: Prefs.LineWidth

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("文件监听")
                .font(.system(size: size * 1.4, weight: .semibold, design: font == .serif ? .serif : .default))
            Text("通过 DispatchSource 监听文件描述符，写入完成后重新渲染，并保持当前的滚动位置。")
                .font(.system(size: size, design: font == .serif ? .serif : .default))
                .lineSpacing(size * 0.85)
        }
        .frame(width: Double(width.points) * 0.55, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .animation(.easeOut(duration: 0.15), value: width)
    }
}

private struct CheckLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.tint)
            configuration.title
        }
    }
}

/// Settings from anywhere in the app: the app menu's own 设置… item (⌘,), which SwiftUI's Settings scene owns.
/// Views in Folio's AppKit windows and AppKit menus have no openSettings action to call.
enum SettingsWindow {
    static func show() {
        guard let menu = NSApp.mainMenu?.items.first?.submenu,
              let index = menu.items.firstIndex(where: {
                  $0.keyEquivalent == "," && $0.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask) == .command
              }) else { return }
        NSApp.activate()
        menu.performActionForItem(at: index)
    }
}
