import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct ReaderView: View {
    @Bindable var model: ReaderModel
    @AppStorage(AccentOption.storageKey) private var accent: AccentOption = .green
    @AppStorage(Prefs.Key.documentAccent) private var documentAccent = ""
    @AppStorage(Prefs.Key.windowOpacity) private var opacity: Double = 100
    @AppStorage("sidebarWidth") private var sidebarWidth: Double = 244

    /// The sidebar is one flush, full-height glass panel (not the floating inset one NavigationSplitView
    /// draws), so the window is laid out by hand: sidebar | header over the document.
    var body: some View {
        HStack(spacing: 0) {
            if model.sidebarVisible {
                SidebarView(model: model)
                    .padding(.top, 46) // below the traffic lights
                    .overlay(alignment: .top) { WindowDragArea().frame(height: 46) }
                    .frame(width: sidebarWidth)
                    .background { SidebarMaterial().ignoresSafeArea() }
                    .overlay(alignment: .trailing) { SidebarEdge(width: $sidebarWidth) }
                    .transition(.move(edge: .leading))
            }
            VStack(spacing: 0) {
                ReaderHeader(model: model)
                ReaderDetail(model: model)
            }
            .background {
                // Below 100 % the page lets the desktop show through.
                Color(nsColor: Palette.documentBackground).opacity(opacity / 100)
                    .ignoresSafeArea()
            }
        }
        .ignoresSafeArea(edges: .top)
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
        .onChange(of: opacity, initial: true) { _, value in model.setTranslucent(value < 100) }
    }
}

/// Title and path on the left, search and actions on the right, in the title bar's place.
/// Dragging its empty space moves the window.
struct ReaderHeader: View {
    let model: ReaderModel

    var body: some View {
        HStack(spacing: 10) {
            TitleButton(model: model)
            Spacer(minLength: 12)
            let searching = model.search.isOpen
            // Kept in the window while closed so ⌘F focuses it at once: a field that only appears on ⌘F
            // takes focus a few frames late, and the first keystrokes land in the sidebar filter.
            DocumentSearchField(search: model.search)
                .glassEffect(.regular, in: Capsule())
                .frame(width: searching ? nil : 0)
                .opacity(searching ? 1 : 0)
                .disabled(!searching)
                .accessibilityHidden(!searching)
            if searching {
                Button { model.search.close() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 36, height: 36)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Circle())
                .help("关闭搜索")
                .accessibilityLabel("关闭搜索")
            }
            HStack(spacing: 0) {
                if !model.search.isOpen {
                    HeaderButton("查找", symbol: "magnifyingglass") { model.search.open() }
                        .disabled(model.content != .text)
                }
                HeaderButton("在编辑器中打开", symbol: "square.and.pencil") { model.openInEditor() }
                    .disabled(model.fileURL == nil)
                if let url = model.fileURL {
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 14, weight: .medium))
                            .frame(width: 38, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("共享")
                    .accessibilityLabel("共享")
                }
            }
            .padding(.horizontal, 4)
            .glassEffect(.regular, in: Capsule())
        }
        // With the sidebar hidden, the traffic lights sit over the header's leading edge.
        .padding(.leading, model.sidebarVisible ? 10 : 78)
        .padding(.trailing, 12)
        .frame(height: 52)
        .background(WindowDragArea())
        .animation(.easeOut(duration: 0.2), value: model.sidebarVisible)
    }
}

private struct HeaderButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    init(_ title: String, symbol: String, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 38, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}

/// The sidebar's background: the system sidebar material, blurred desktop behind the window. It stays
/// the same when the window is inactive instead of turning flat grey.
struct SidebarMaterial: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = material
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
    }
}

/// Empty space in the title bar's place. Reader windows don't move by their title bar (see
/// ReaderWindowController), so dragging these areas is what moves the window, and a double click does
/// what the title bar's would (System Settings › Desktop & Dock).
struct WindowDragArea: View {
    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                guard let window = NSApp.keyWindow else { return }
                switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
                case "Minimize": window.performMiniaturize(nil)
                case "None": break
                default: window.performZoom(nil)
                }
            })
    }
}

/// A hairline between sidebar and page that also resizes the sidebar.
private struct SidebarEdge: View {
    @Binding var width: Double
    @State private var start: Double?
    @State private var hover = false

    var body: some View {
        Rectangle()
            .fill(Color(nsColor: Palette.separator))
            .frame(width: 0.5)
            .ignoresSafeArea()
            .overlay {
                Color.clear
                    .frame(width: 8)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside != hover {
                            hover = inside
                            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let from = start ?? width
                                if start == nil { start = from }
                                width = min(max(from + value.translation.width, 200), 420)
                            }
                            .onEnded { _ in start = nil }
                    )
                    .accessibilityLabel("拖动调整边栏宽度")
            }
    }
}

struct ReaderDetail: View {
    let model: ReaderModel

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
