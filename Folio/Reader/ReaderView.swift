import SwiftUI
import WebKit

struct ReaderView: View {
    /// The coordinate space drops and the pane area are measured in.
    static let space = "reader"

    @Bindable var model: ReaderModel
    @AppStorage(AccentOption.storageKey) private var accent: AccentOption = .green
    @AppStorage(Prefs.Key.documentAccent) private var documentAccent = ""
    @AppStorage(Prefs.Key.windowOpacity) private var opacity: Double = 100
    @AppStorage(SidebarView.widthKey) private var sidebarWidth: Double = SidebarView.defaultWidth
    @AppStorage(InspectorSection.widthKey) private var inspectorWidth: Double = Inspector.defaultWidth
    /// For how far the columns' edges can be dragged.
    @State private var width: Double = 0

    /// Three columns as tall as the window: the sidebar and the right column (Inspector) on the sidebar material,
    /// the page between them. The sidebar is one flush panel (not the floating inset one NavigationSplitView draws),
    /// so the window is laid out by hand. The header lies over the page and the right column, and everything below
    /// it starts at the same height; the page's scroll bar is at the window's right edge. As the window narrows the
    /// right column folds away, then the sidebar, down to the reading area's minimum width (ReaderModel.layoutColumns).
    var body: some View {
        HStack(spacing: 0) {
            if model.sidebarVisible {
                SidebarView(model: model)
                    .padding(.top, ReaderHeader.height) // below the traffic lights
                    .overlay(alignment: .top) {
                        WindowDragArea()
                            .frame(height: ReaderHeader.height)
                            .overlay(alignment: .trailing) {
                                SidebarToggle(model: model).padding(.trailing, 8)
                            }
                    }
                    .frame(width: sidebarWidth)
                    .background { SidebarMaterial().ignoresSafeArea() }
                    .overlay(alignment: .trailing) { SidebarEdge(width: $sidebarWidth, limit: columnLimit(besides: inspectorVisibleWidth)) }
                    .transition(.move(edge: .leading))
            }
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    Color.clear.frame(height: ReaderHeader.height)
                    if model.panes.count == 2 {
                        CompareBar(model: model)
                            .transition(.opacity)
                    }
                    PaneArea(model: model)
                }
                .background {
                    // Below 100 % the page lets the desktop show through.
                    Color(nsColor: Palette.documentBackground).opacity(opacity / 100)
                        .ignoresSafeArea()
                }
                if model.inspectorVisible {
                    Inspector(model: model, limit: columnLimit(besides: model.sidebarVisible ? sidebarWidth : 0))
                        .transition(.move(edge: .trailing))
                }
            }
            .overlay(alignment: .top) { ReaderHeader(model: model) }
            .overlay(alignment: .trailing) {
                EdgeScroller(pane: model.focused, enabled: model.focused.content == .text)
                    .frame(width: 14)
                    .padding(.top, ReaderHeader.height)
            }
        }
        .ignoresSafeArea(edges: .top)
        .coordinateSpace(.named(ReaderView.space))
        .tint(accent.color)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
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
            // Files show where they will land over the panes (PaneArea); folders open a new window.
            if model.isDropTargeted && model.dropZone == nil {
                DropOverlay(url: model.dropTarget)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .topLeading) {
            // In place of the system's green + badge (ReaderWindow takes drops as generic, which draws none), one
            // in the accent color.
            if model.isDropTargeted, let point = model.dropPoint {
                DropBadge()
                    .offset(x: point.x + 6, y: point.y + 10)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.isDropTargeted)
        .onChange(of: model.panes.count, initial: true) { model.fitWindow() }
        .onChange(of: sidebarWidth) { model.layoutColumns() }
        .onChange(of: inspectorWidth) { model.layoutColumns() }
        .onChange(of: accent) { model.updateDocumentAccent() }
        .onChange(of: documentAccent) { model.updateDocumentAccent() }
        .onChange(of: opacity, initial: true) { _, value in model.setTranslucent(value < 100) }
    }

    private var inspectorVisibleWidth: Double { model.inspectorVisible ? inspectorWidth : 0 }

    /// How wide a side column may be dragged beside the other one, keeping the reading area at its minimum.
    private func columnLimit(besides other: Double) -> Double {
        width > 0 ? width - other - model.minReadingWidth : .infinity
    }
}

/// Shows or hides the sidebar: a glass circle at the right of the sidebar's top band, or after the traffic lights
/// while it is hidden.
private struct SidebarToggle: View {
    let model: ReaderModel

    var body: some View {
        let title = model.sidebarVisible ? "隐藏边栏" : "显示边栏"
        Button { model.toggleSidebar() } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .padding(4)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .help(ShortcutStore.shared.shortcut(for: .toggleSidebar).map { "\(title)（\($0.display)）" } ?? title)
        .accessibilityLabel(title)
    }
}

/// Title and path on the left; on the right the right column's button (search, notes and the timeline are its
/// cards) and ⋯. In the title bar's place, over the page and the right column; dragging its empty space moves the
/// window.
struct ReaderHeader: View {
    static let height: Double = 52

    let model: ReaderModel

    var body: some View {
        HStack(spacing: 8) {
            if !model.sidebarVisible {
                SidebarToggle(model: model)
                    .transition(.opacity)
            }
            TitleButton(model: model)
            Spacer(minLength: 12)
            HStack(spacing: 4) {
                if model.focused.comments.available {
                    let reviewTitle = ShortcutStore.shared.shortcut(for: .reviewMode).map { "修订模式（\($0.display)）" } ?? "修订模式"
                    HeaderButton(reviewTitle, symbol: "highlighter", on: model.reviewMode, tint: model.reviewMode) {
                        model.toggleReviewMode()
                    }
                }
                if model.focused.canEdit {
                    HeaderButton(model.showSource ? "完成编辑" : "编辑", symbol: "pencil", on: model.showSource, tint: model.showSource) {
                        model.toggleSource()
                    }
                }
                if model.focused.comments.available && !model.focused.comments.threads.isEmpty {
                    HeaderButton("评论", symbol: "text.bubble", on: model.isShowing(.comments)) {
                        model.showComments()
                    }
                    .overlay(alignment: .topTrailing) {
                        if model.focused.comments.needsAttention {
                            Circle().fill(.tint).frame(width: 7, height: 7).offset(x: -4, y: 4)
                                .accessibilityLabel(model.focused.comments.hasUnread ? "有新回复" : "有待确认评论")
                        }
                    }
                }
                HeaderButton(model.inspectorVisible ? "隐藏右侧栏" : "显示右侧栏", symbol: "sidebar.right", on: model.inspectorVisible) {
                    model.toggleInspector()
                }
                MoreMenu(model: model)
            }
            .padding(4)
            .glassEffect(.regular, in: Capsule())
        }
        // With the sidebar hidden, the traffic lights sit over the header's leading edge.
        .padding(.leading, model.sidebarVisible ? 10 : 88)
        .padding(.trailing, 8)
        .frame(height: Self.height)
        .background(WindowDragArea())
        .animation(.easeOut(duration: 0.2), value: model.sidebarVisible)
    }
}

/// ⋯ in the header: what is used less often than search, notes and the timeline. The shortcuts are in the
/// menu bar.
private struct MoreMenu: View {
    let model: ReaderModel

    var body: some View {
        Menu {
            Button("在编辑器中打开") { model.openInEditor() }
                .disabled(model.fileURL == nil)
            if let url = model.fileURL {
                ShareLink("共享…", item: url)
            }
            Divider()
            Button("在分屏中打开…") { model.showQuickOpen(.split) }
                .disabled(!model.canPickFiles)
            Button("与…对比…") { model.showQuickOpen(.compare) }
                .disabled(!model.canPickFiles || model.content != .text)
            Divider()
            Button("设置…") { SettingsWindow.show() }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("更多")
        .accessibilityLabel("更多")
    }
}

private struct HeaderButton: View {
    let title: String
    let symbol: String
    /// A toggle that is on: drawn pressed.
    var on = false
    /// Drawn in the accent color (the pencil while editing).
    var tint = false
    let action: () -> Void

    init(_ title: String, symbol: String, on: Bool = false, tint: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.on = on
        self.tint = tint
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .frame(width: 28, height: 28)
                .background(Circle().fill(tint ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(Color(nsColor: Palette.pressed))).opacity(on ? 1 : 0))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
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
    /// The widest the window leaves room for.
    let limit: Double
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
                                width = min(max(from + value.translation.width, 200), max(200, min(420, limit)))
                            }
                            .onEnded { _ in start = nil }
                    )
                    .accessibilityLabel("拖动调整边栏宽度")
            }
    }
}

struct WebReader: NSViewRepresentable {
    let view: ReaderWebView

    func makeNSView(context: Context) -> ReaderWebView { view }
    func updateNSView(_ nsView: ReaderWebView, context: Context) {}
}

// MARK: - Drop target

/// Over the panes while a file or folder is dragged over the window (ReaderWindow takes the drop).
struct DropOverlay: View {
    let url: URL?

    var body: some View {
        let isFolder = url?.isDirectory ?? false
        ZStack {
            DropBackdrop()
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

/// Under a drop target: the page behind it blurred, so the words on it read clearly.
struct DropBackdrop: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(.regularMaterial)
    }
}

/// The + by the pointer while a file is dragged over the window.
private struct DropBadge: View {
    var body: some View {
        Image(systemName: "plus")
            .font(.system(size: 10, weight: .heavy))
            .foregroundStyle(.white)
            .frame(width: 18, height: 18)
            .background(Circle().fill(.tint))
            .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
    }
}
