import SwiftUI

/// The reading area right of the sidebar: one to four panes side by side with draggable dividers between them
/// (docs/feature-plan.md §5). While a file is dragged over it, it shows where the file will land.
struct PaneArea: View {
    let model: ReaderModel

    var body: some View {
        GeometryReader { geo in
            let total = geo.size.width
            let widths = model.widths.count == model.panes.count ? model.widths : PaneLayout.equal(model.panes.count)
            let frames = PaneLayout.frames(widths, total: total)
            HStack(spacing: 0) {
                ForEach(Array(model.panes.enumerated()), id: \.element.id) { index, pane in
                    PaneView(pane: pane, model: model)
                        .frame(width: max(0, frames[index].upperBound - frames[index].lowerBound))
                        .overlay(alignment: .trailing) {
                            if index < model.panes.count - 1 {
                                PaneDivider(model: model, index: index, total: total)
                            }
                        }
                }
            }
            .overlay(alignment: .topLeading) {
                dropPreview(frames: frames, total: total)
                    .frame(height: geo.size.height)
                    .animation(.easeOut(duration: 0.15), value: model.dropZone)
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(ReaderView.space)) } action: { frame in
            model.paneAreaFrame = frame
        }
    }

    @ViewBuilder private func dropPreview(frames: [ClosedRange<Double>], total: Double) -> some View {
        if model.isDropTargeted, let zone = model.dropZone {
            switch zone {
            case .replace(let index) where frames.indices.contains(index):
                DropOverlay(url: model.dropTarget)
                    .frame(width: frames[index].upperBound - frames[index].lowerBound)
                    .offset(x: frames[index].lowerBound)
                    .transition(.opacity)
            case .insert(let index):
                // Where the new pane will be once the panes share the width equally.
                let width = total / Double(model.panes.count + 1)
                SplitDropPreview(url: model.dropTarget)
                    .frame(width: width)
                    .offset(x: Double(index) * width)
                    .transition(.opacity)
            default:
                EmptyView()
            }
        }
    }
}

/// One pane: its title row (with two or more panes), the gone banner, and the page or a state message.
struct PaneView: View {
    let pane: Pane
    let model: ReaderModel

    var body: some View {
        let focused = pane.id == model.focusedID
        VStack(spacing: 0) {
            if model.panes.count > 1 {
                PaneTitle(pane: pane, model: model, focused: focused)
            }
            if let timeline = pane.diffTimeline {
                DiffBar(timeline: timeline)
                    .transition(.opacity)
            }
            if pane.gone {
                GoneBanner(pane: pane, model: model)
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if let session = pane.session, let banner = session.banner {
                EditBanner(pane: pane, session: session, banner: banner)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            ZStack {
                WebReader(view: pane.web.view)
                    .opacity(pane.content == .text && !pane.showsEditor ? 1 : 0)
                if let session = pane.session {
                    EditorHost(editor: session.editor, visible: pane.showsEditor)
                        .opacity(pane.showsEditor ? 1 : 0)
                }
                if !pane.showsEditor {
                    stateView
                        .contentShape(Rectangle())
                        .simultaneousGesture(TapGesture().onEnded { model.select(pane) })
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: pane.gone)
        .animation(.easeOut(duration: 0.2), value: pane.diffTimeline != nil)
        .animation(.easeOut(duration: 0.2), value: pane.showsEditor)
        .animation(.easeOut(duration: 0.2), value: pane.session?.banner)
    }

    @ViewBuilder private var stateView: some View {
        switch pane.content {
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
                action: ("仍以文本打开", { pane.openAsTextAnyway() })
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

/// With two or more panes: the file's name, in the accent color on the current pane; × appears on hover.
private struct PaneTitle: View {
    let pane: Pane
    let model: ReaderModel
    let focused: Bool
    @State private var hover = false

    var body: some View {
        HStack(spacing: 6) {
            if let url = pane.fileURL {
                Image(nsImage: FileIcons.icon(for: url, size: 14))
                    .resizable()
                    .frame(width: 14, height: 14)
            }
            Text(pane.fileURL?.lastPathComponent ?? "没有文件")
                .font(.system(size: 12, weight: focused ? .semibold : .regular))
                .foregroundStyle(focused ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .truncationMode(.middle)
            if pane.isDirty {
                Circle()
                    .fill(.secondary)
                    .frame(width: 6, height: 6)
                    .accessibilityLabel("未存储")
            }
            Spacer(minLength: 0)
            Button { model.closePane(pane) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .opacity(hover ? 1 : 0)
            .help("关闭窗格")
            .accessibilityLabel("关闭窗格")
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
        .contentShape(Rectangle())
        .onTapGesture { model.select(pane) }
        .onHover { hover = $0 }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color(nsColor: Palette.separator))
                .frame(height: 0.5)
        }
        .help(pane.fileURL?.path ?? "")
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(focused ? .isSelected : [])
    }
}

/// A hairline between two panes that also moves the width from one to the other.
private struct PaneDivider: View {
    let model: ReaderModel
    let index: Int
    let total: Double
    @State private var start: [Double]?
    @State private var hover = false

    var body: some View {
        Rectangle()
            .fill(hover || start != nil ? AnyShapeStyle(.tint.opacity(0.7)) : AnyShapeStyle(Color(nsColor: Palette.separator)))
            .frame(width: hover || start != nil ? 1.5 : 0.5)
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
                                let from = start ?? model.widths
                                if start == nil { start = from }
                                model.widths = PaneLayout.resize(from, divider: index, by: value.translation.width, total: total)
                            }
                            .onEnded { _ in
                                start = nil
                                Session.scheduleSave()
                            }
                    )
                    .accessibilityLabel("拖动调整窗格宽度")
            }
            .animation(.easeOut(duration: 0.15), value: hover)
    }
}

/// Where a file dropped at a pane's edge will open: the new pane's place, tinted.
private struct SplitDropPreview: View {
    let url: URL?

    var body: some View {
        ZStack {
            DropBackdrop()
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.tint.opacity(0.16))
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.tint, lineWidth: 2)
            VStack(spacing: 10) {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.tint)
                Text(url.map { "在此分屏打开「\($0.lastPathComponent)」" } ?? "在此分屏打开")
                    .font(.system(size: 15, weight: .semibold))
                    .multilineTextAlignment(.center)
            }
            .padding(20)
        }
        .padding(10)
        .allowsHitTesting(false)
    }
}
