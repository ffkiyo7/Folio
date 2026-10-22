import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct ReaderView: View {
    @Bindable var model: ReaderModel
    @AppStorage(AccentOption.storageKey) private var accent: AccentOption = .green
    @AppStorage(Prefs.Key.documentAccent) private var documentAccent = ""
    @AppStorage(Prefs.Key.windowOpacity) private var opacity: Double = 100

    var body: some View {
        NavigationSplitView(columnVisibility: $model.columnVisibility) {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 200, ideal: 244, max: 420)
        } detail: {
            ReaderDetail(model: model)
        }
        .navigationTitle(model.title)
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                TitleButton(model: model)
            }
            .sharedBackgroundVisibility(.hidden)

            if model.search.isOpen {
                ToolbarItem(placement: .primaryAction) {
                    DocumentSearchField(search: model.search)
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    Button("关闭搜索", systemImage: "xmark") { model.search.close() }
                        .help("关闭搜索")
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }

            ToolbarItemGroup(placement: .primaryAction) {
                if !model.search.isOpen {
                    Button("查找", systemImage: "magnifyingglass") { model.search.open() }
                        .help("在文档中搜索")
                        .disabled(model.content != .text)
                }
                Button("在编辑器中打开", systemImage: "square.and.pencil") { model.openInEditor() }
                    .help("在编辑器中打开")
                    .disabled(model.fileURL == nil)
                if let url = model.fileURL {
                    ShareLink(item: url) {
                        Label("共享", systemImage: "square.and.arrow.up")
                    }
                    .help("共享")
                }
            }
        }
        .tint(accent.color)
        .onDrop(of: [.fileURL], delegate: WindowDropDelegate(model: model))
        .overlay(alignment: .top) {
            if let quickOpen = model.quickOpen {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.001)
                        .onTapGesture { model.quickOpen = nil }
                    QuickOpenPanel(quickOpen: quickOpen, onPick: model.pickQuickOpen, onClose: { model.quickOpen = nil })
                        .padding(.top, 90)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.quickOpen != nil)
        .overlay {
            if model.isDropTargeted {
                DropOverlay(url: model.dropTarget)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.isDropTargeted)
        .onChange(of: accent) { model.updateDocumentAccent() }
        .onChange(of: documentAccent) { model.updateDocumentAccent() }
        .background {
            if opacity < 100 {
                ZStack {
                    BehindWindowBlur()
                    Color(nsColor: Palette.documentBackground).opacity(max(opacity, 40) / 100)
                }
                .ignoresSafeArea()
            }
        }
        .onChange(of: opacity, initial: true) { _, value in model.setTranslucent(value < 100) }
    }
}

struct ReaderDetail: View {
    let model: ReaderModel
    @AppStorage(Prefs.Key.windowOpacity) private var opacity: Double = 100

    var body: some View {
        VStack(spacing: 0) {
            if model.gone {
                GoneBanner(model: model)
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            ZStack(alignment: .topTrailing) {
                WebReader(view: model.web.view)
                    .opacity(model.content == .text ? 1 : 0)
                stateView
                if model.search.isOpen && model.search.showResults && !model.search.query.isEmpty {
                    DocumentSearchResults(search: model.search)
                        .padding(.top, 2)
                        .padding(.trailing, 140)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: model.search.showResults)
        }
        .animation(.easeOut(duration: 0.2), value: model.gone)
        // Below 100 % the window-wide translucent background (ReaderView) shows through instead.
        .background(opacity < 100 ? Color.clear : Color(nsColor: Palette.documentBackground))
    }

    @ViewBuilder private var stateView: some View {
        switch model.content {
        case .empty:
            StateMessage(
                symbol: "doc",
                title: "这个文件还是空的",
                message: "有内容写入后会自动显示在这里。"
            )
        case .binary:
            StateMessage(
                symbol: "doc.questionmark",
                title: "这看起来不是文本文件",
                message: "它可能是图片、压缩包或其他二进制文件。也可以像记事本那样硬打开，内容多半是乱码。",
                action: ("仍以文本打开", { model.openAsTextAnyway() })
            )
        case .failed(let message):
            StateMessage(symbol: "exclamationmark.triangle", title: "无法打开这个文件", message: message)
        case .noFile:
            StateMessage(
                symbol: "folder",
                title: "这个文件夹里没有可以打开的文件",
                message: "有文本文件出现后会自动打开。"
            )
        case .loading, .text:
            EmptyView()
        }
    }
}

struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .underWindowBackground
        // Stays translucent when the window is inactive, instead of turning flat grey.
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct WebReader: NSViewRepresentable {
    let view: ReaderWebView

    func makeNSView(context: Context) -> ReaderWebView { view }
    func updateNSView(_ nsView: ReaderWebView, context: Context) {}
}

// MARK: - Drop target

/// Dropping files or folders on the window (DragDrop board). The web view passes drags through to here.
struct WindowDropDelegate: DropDelegate {
    let model: ReaderModel

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL]) }

    func dropEntered(info: DropInfo) {
        model.isDropTargeted = true
        model.dropTarget = nil
        guard let provider = info.itemProviders(for: [.fileURL]).first else { return }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            Task { @MainActor in
                if model.isDropTargeted { model.dropTarget = url }
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }

    func dropExited(info: DropInfo) {
        model.isDropTargeted = false
        model.dropTarget = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        model.isDropTargeted = false
        model.dropTarget = nil
        let providers = info.itemProviders(for: [.fileURL])
        Task { @MainActor in
            var urls: [URL] = []
            for provider in providers {
                if let url = await provider.loadFileURL() { urls.append(url) }
            }
            model.handleDrop(urls)
        }
        return !providers.isEmpty
    }
}

private extension NSItemProvider {
    func loadFileURL() async -> URL? {
        await withCheckedContinuation { continuation in
            _ = loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
        }
    }
}

struct DropOverlay: View {
    let url: URL?

    var body: some View {
        let isFolder = url?.isDirectory ?? false
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.tint.opacity(0.1))
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.tint, lineWidth: 2)
            VStack(spacing: 12) {
                if let url {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable()
                        .frame(width: 64, height: 64)
                    Text("松开以打开「\(url.lastPathComponent)」")
                        .font(.system(size: 17, weight: .semibold))
                    if isFolder {
                        Text("在新窗口中打开，当前窗口保持不变")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("松开以打开")
                        .font(.system(size: 17, weight: .semibold))
                }
            }
            .padding(24)
        }
        .padding(10)
        .allowsHitTesting(false)
    }
}
