import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings board: 通用 (default apps, quick open, reading, file updates) and 外观 (theme, accent, body text).
struct SettingsView: View {
    @AppStorage(AccentOption.storageKey) private var accent: AccentOption = .green

    var body: some View {
        TabView {
            Tab("通用", systemImage: "gearshape") {
                GeneralSettings()
            }
            Tab("外观", systemImage: "paintpalette") {
                AppearanceSettings()
            }
        }
        .frame(width: 560)
        .tint(accent.color)
        .onChange(of: accent) { AccentOption.applyToAppKit() }
    }
}

private struct GeneralSettings: View {
    private let defaults = DefaultApps.shared
    @AppStorage(Prefs.Key.restoreSession) private var restoreSession = true
    @AppStorage(Prefs.Key.autoReload) private var autoReload = true
    @AppStorage(Prefs.Key.reloadNotice) private var reloadNotice = true
    @AppStorage(Prefs.Key.afterReload) private var afterReload: Prefs.AfterReload = .keep
    @AppStorage(Prefs.Key.linkTarget) private var linkTarget: Prefs.LinkTarget = .current
    @AppStorage(Prefs.Key.fileManager) private var fileManager = FileManagerApp.current.id
    @AppStorage(ExternalEditor.storageKey) private var editor = ExternalEditor.currentID ?? ""
    @State private var editors = ExternalEditor.choices

    var body: some View {
        Form {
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

            QuickOpenSettings()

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
                Toggle(isOn: $restoreSession) {
                    Text("启动时恢复上次的窗口")
                    Text("回到上次的文件夹、文件和滚动位置")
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
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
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

private struct QuickOpenSettings: View {
    private let tool = CommandLineTool.shared

    var body: some View {
        Section("快速打开") {
            LabeledContent {
                HotKeyRecorder()
            } label: {
                Text("唤出最近的文件夹")
                Text("在任何 app 里按下，弹出最近打开过的文件夹")
            }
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
                    Text("强调色")
                    Text("按钮、开关、选中项等整个应用的界面")
                }
                Picker(selection: $documentAccent) {
                    Text("跟随强调色").tag("")
                    Divider()
                    ForEach(AccentOption.allCases.filter { $0 != .system }) { option in
                        Label { Text(option.label) } icon: {
                            Image(systemName: "circle.fill").foregroundStyle(option.color)
                        }
                        .tag(option.rawValue)
                    }
                } label: {
                    Text("文档强调色")
                    Text("文档里的链接、搜索高亮和选中文字")
                }
                LabeledContent("窗口透明度") {
                    HStack {
                        Slider(value: $opacity, in: 40...100, step: 5)
                            .frame(width: 180)
                        Text("\(Int(opacity))%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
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
        .fixedSize(horizontal: false, vertical: true)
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
