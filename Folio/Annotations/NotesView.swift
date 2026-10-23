import SwiftUI

/// The notes card in the right column (Annotate board, 显示批注): the focused pane's annotations in the order they
/// appear, each with its number on the page, when it was made, the passage and the note. A click goes to the
/// passage. Those whose passage is gone are kept under "N 条批注找不到原文", to copy or delete.
struct NotesView: View {
    let pane: Pane
    @Bindable var model: ReaderModel
    @State private var showsLost = false

    var body: some View {
        VStack(spacing: 6) {
            if !pane.missingIDs.isEmpty {
                LostRow(count: lost.count, expanded: $showsLost)
            }

            if pane.showsDiff {
                message("正在查看差异", detail: "回到文档后可以看到批注。")
            } else if !pane.annotatable && pane.content == .text && pane.kind.isMarkdown {
                message("显示渲染结果后可以看到批注", detail: "批注标在渲染后的文字上。")
            } else if !pane.annotatable {
                message("这个文件不能批注", detail: "可以批注 Markdown 和纯文本文件。")
            } else if showsLost {
                list(lost, numbered: false)
            } else if cards.isEmpty {
                message("还没有批注", detail: "选中文字，在弹出的浮条里选一种颜色，或者添加笔记。")
            } else {
                list(cards, numbered: true)
            }
        }
        .onChange(of: pane.missingIDs.isEmpty) { _, none in if none { showsLost = false } }
    }

    /// Found ones in document order, then any the page hasn't placed yet.
    private var cards: [Annotation] {
        let byID = Dictionary(uniqueKeysWithValues: pane.annotations.map { ($0.id, $0) })
        let placed = pane.placedIDs.compactMap { byID[$0] }
        let known = Set(pane.placedIDs).union(pane.missingIDs)
        return placed + pane.annotations.filter { !known.contains($0.id) }
    }

    private var lost: [Annotation] {
        let missing = Set(pane.missingIDs)
        return pane.annotations.filter { missing.contains($0.id) }
    }

    /// The inspector scrolls a picked card into view (Inspector).
    private func list(_ items: [Annotation], numbered: Bool) -> some View {
        LazyVStack(spacing: 8) {
            ForEach(items) { annotation in
                NoteCard(annotation: annotation,
                         number: numbered ? pane.placedIDs.firstIndex(of: annotation.id).map { $0 + 1 } : nil,
                         lost: !numbered, pane: pane, model: model)
                    .id(annotation.id)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(numbered ? "批注" : "找不到原文的批注")
    }

    private func message(_ title: String, detail: String) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
    }
}

private struct LostRow: View {
    let count: Int
    @Binding var expanded: Bool

    var body: some View {
        Button { expanded.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: expanded ? "chevron.left" : "exclamationmark.triangle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(expanded ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color(nsColor: Palette.warning)))
                Text(expanded ? "返回批注" : "\(count) 条批注找不到原文")
                    .font(.system(size: 12, weight: .medium))
                Spacer(minLength: 0)
                if !expanded {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: Palette.fieldFill)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct NoteCard: View {
    let annotation: Annotation
    /// Its number on the page; nil when lost.
    let number: Int?
    let lost: Bool
    let pane: Pane
    @Bindable var model: ReaderModel
    @FocusState private var editing: Bool
    @State private var hovering = false

    private var selected: Bool { model.selectedAnnotation == annotation.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let number {
                    Text("\(number)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(annotation.color.swiftUIColor)
                }
                Text(HistoryTime.clock(annotation.created))
                Spacer(minLength: 0)
                if lost {
                    Button("拷贝") { copy() }
                        .buttonStyle(.borderless)
                    Button("删除") { pane.deleteAnnotation(annotation.id) }
                        .buttonStyle(.borderless)
                } else if hovering || selected {
                    actions
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(height: 16)

            ExpandableText(text: annotation.quote, lineLimit: 3)
                .font(.system(size: 12))
                .foregroundStyle(lost ? .secondary : .primary)
                .padding(.leading, 9)
                .overlay(alignment: .leading) {
                    Capsule().fill(annotation.color.swiftUIColor).frame(width: 3)
                }

            if !lost || !annotation.note.isEmpty {
                TextField("添加笔记…", text: noteBinding, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(1...12)
                    .focused($editing)
                    .disabled(lost)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: Palette.fieldFill).opacity(selected ? 1.6 : 0.8))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.tint.opacity(selected ? 0.55 : 0), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { go() }
        .onHover { hovering = $0 }
        .contextMenu { menu }
        .onAppear { focusIfNew() }
        .onChange(of: model.editingAnnotation) { _, _ in focusIfNew() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(number.map { "批注 \($0)" } ?? "找不到原文的批注")
    }

    private var noteBinding: Binding<String> {
        Binding {
            annotation.note
        } set: { text in
            var changed = annotation
            changed.note = text
            pane.update(changed)
        }
    }

    private var actions: some View {
        Menu {
            menu
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 18, height: 16)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("更多")
    }

    @ViewBuilder private var menu: some View {
        if !lost {
            ForEach(Annotation.Color.allCases) { color in
                Button {
                    var changed = annotation
                    changed.color = color
                    pane.update(changed)
                } label: {
                    if color == annotation.color {
                        Label(color.label, systemImage: "checkmark")
                    } else {
                        Text(color.label)
                    }
                }
            }
            Divider()
        }
        Button("拷贝") { copy() }
        Button("删除批注", role: .destructive) { pane.deleteAnnotation(annotation.id) }
    }

    private func go() {
        model.selectedAnnotation = annotation.id
        if !lost { pane.web.send(.scrollToAnnotation(annotation.id)) }
    }

    /// The passage, with the note below it when there is one.
    private func copy() {
        let text = annotation.note.isEmpty ? annotation.quote : annotation.quote + "\n\n" + annotation.note
        Pasteboard.copy(text)
        model.showCopied("已拷贝批注")
    }

    private func focusIfNew() {
        guard model.editingAnnotation == annotation.id else { return }
        model.editingAnnotation = nil
        DispatchQueue.main.async { editing = true }
    }
}

/// A passage cut to `lineLimit` lines, with 展开全文 under it when it doesn't fit and 收起 once it is open.
private struct ExpandableText: View {
    let text: String
    let lineLimit: Int
    @State private var expanded = false
    @State private var cutHeight: Double = 0
    @State private var fullHeight: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text)
                .lineLimit(expanded ? nil : lineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: Double.self) { $0.size.height } action: { if !expanded { cutHeight = $0 } }
                // The whole text at the same width, to tell whether the cut one leaves anything out.
                .background(alignment: .topLeading) {
                    Text(text)
                        .fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .onGeometryChange(for: Double.self) { $0.size.height } action: { fullHeight = $0 }
                }
            if fullHeight > cutHeight + 1 {
                Button(expanded ? "收起" : "展开全文") {
                    withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tint)
            }
        }
    }
}
