import AppKit
import SwiftUI

/// The box that opens under a selection after 评论 (Comments board): the comment, 取消, and the send button.
/// ⌘↩ sends, Esc cancels. Sending writes the comment into the file at once.
enum CommentComposer {
    private static var current: NSPopover?

    static func show(relativeTo rect: CGRect, of view: NSView, send: @escaping (String) -> Void) {
        current?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        let close: () -> Void = { [weak popover] in popover?.close() }
        popover.contentViewController = NSHostingController(rootView: ComposerView(send: { text in
            send(text)
            close()
        }, cancel: close))
        current = popover
        let anchor = rect.width > 0 || rect.height > 0 ? rect : CGRect(x: rect.minX, y: rect.minY, width: 1, height: 1)
        popover.show(relativeTo: anchor.intersection(view.bounds).isNull ? CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1) : anchor,
                     of: view, preferredEdge: .maxY)
    }
}

private struct ComposerView: View {
    let send: (String) -> Void
    let cancel: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text("评论")
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .accessibilityLabel("评论内容")
            }
            .font(.system(size: 13))
            .frame(minHeight: 40, maxHeight: 140)
            HStack(spacing: 4) {
                Button("取消", action: cancel)
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .keyboardShortcut(.cancelAction)
                Button { send(text) } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(.tint))
                }
                .buttonStyle(.plain)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
                .keyboardShortcut(.return, modifiers: .command)
                .help("发送（⌘↩）")
                .accessibilityLabel("发送")
            }
        }
        .padding(EdgeInsets(top: 10, leading: 10, bottom: 8, trailing: 10))
        .frame(width: 300)
        .onAppear { focused = true }
    }
}

/// The right column's 评论 card: the file's discussions in document order, those an agent marked done waiting for
/// 确认, and the ones already handled (N 条已处理) to reopen.
struct CommentsView: View {
    let pane: Pane
    @Bindable var comments: CommentThreads
    @State private var showArchived = false
    @State private var showRemoved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let failure = comments.failure {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(Color(nsColor: Palette.warning))
                    Text("没有写进文件：" + failure)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("好") { comments.dismissFailure() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                }
                .padding(8)
            }
            if !comments.available {
                InspectorMessage(title: "只有 Markdown 文件可以评论")
            } else if comments.threads.isEmpty && comments.archived.isEmpty {
                InspectorMessage(title: "还没有评论", detail: "选中文字后点“评论”，评论会写进文件，agent 读文件就能看到。")
            }
            ForEach(comments.threads) { thread in
                ThreadCard(thread: thread, comments: comments, selected: comments.selected == thread.id)
                    .id("comment-" + thread.id)
            }
            if !comments.archived.isEmpty || !comments.removed.isEmpty {
                HStack(spacing: 4) {
                    if !comments.archived.isEmpty {
                        Disclosure(symbol: "checkmark", title: "\(comments.archived.count) 条已处理", open: $showArchived)
                    }
                    if !comments.removed.isEmpty {
                        Disclosure(symbol: "trash", title: "\(comments.removed.count) 条评论被移除", open: $showRemoved)
                    }
                }
            }
            if showArchived {
                ForEach(comments.archived) { entry in
                    ArchivedRow(entry: entry, comments: comments)
                }
            }
            if showRemoved {
                ForEach(comments.removed) { thread in
                    RemovedRow(thread: thread, comments: comments)
                }
            }
        }
    }
}

private struct ThreadCard: View {
    let thread: KaniThread
    let comments: CommentThreads
    let selected: Bool
    @State private var reply = ""
    @FocusState private var replying: Bool

    private var pending: Bool { thread.status == .done }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            ForEach(Array(thread.messages.enumerated()), id: \.offset) { index, message in
                MessageRow(message: message, me: comments.me, unread: unread(index), muted: pending)
            }
            footer
        }
        .padding(EdgeInsets(top: 8, leading: 10, bottom: 10, trailing: 6))
        .background(shape.fill(Color(nsColor: pending ? Palette.selection : Palette.documentBackground)))
        .overlay(border)
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onChange(of: replying) { _, now in if now { comments.markRead(thread.id) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(pending ? "已处理，待确认" : "讨论")
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 10, style: .continuous) }

    @ViewBuilder private var border: some View {
        if selected {
            shape.strokeBorder(.tint.opacity(0.6), lineWidth: 1)
        } else {
            shape.strokeBorder(Color(nsColor: Palette.separator), lineWidth: 0.5)
        }
    }

    private func unread(_ index: Int) -> Bool {
        comments.isUnread(thread) && index >= (comments.seen[thread.id] ?? 0)
    }

    private func select() {
        comments.markRead(thread.id)
        comments.selected = thread.id
        comments.pane?.web.send(.scrollToComment(thread.id))
    }

    private var header: some View {
        HStack(spacing: 2) {
            Text((comments.quoteMissing.contains(thread.id) ? "原文已改动 · " : "") + (thread.quote.map { "“\($0)”" } ?? ""))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !pending {
                IconButton(symbol: "checkmark.circle", label: "标记已处理") { comments.resolve(thread.id) }
            }
            Menu {
                Button("拷贝") { comments.copy(thread.id) }
                Divider()
                Button("删除…", role: .destructive) { comments.delete(thread.id) }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("更多")
        }
    }

    @ViewBuilder private var footer: some View {
        if pending {
            HStack(spacing: 6) {
                Button("确认") { comments.resolve(thread.id) }
                    .buttonStyle(CapsuleButtonStyle(primary: true))
                Button("重新打开") { comments.reopen(thread.id) }
                    .buttonStyle(CapsuleButtonStyle(primary: false))
            }
            .padding(.leading, 33)
        } else {
            TextField("回复", text: $reply)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($replying)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(Color(nsColor: Palette.fieldFill)))
                .onSubmit(send)
        }
    }

    private func send() {
        comments.reply(thread.id, reply)
        reply = ""
    }
}

private struct MessageRow: View {
    let message: KaniThread.Message
    let me: String
    let unread: Bool
    let muted: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Text(String(message.author.prefix(1)).uppercased())
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(message.author == me ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(nsColor: Palette.agentChange))))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(message.author)
                        .font(.system(size: 12, weight: .semibold))
                    if let date = message.date.flatMap(Self.date) {
                        Text(HistoryTime.relative(date))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    if unread {
                        Circle().fill(.tint).frame(width: 6, height: 6)
                            .accessibilityLabel("新回复")
                    }
                }
                Text(message.text)
                    .font(.system(size: 13))
                    .foregroundStyle(muted ? .secondary : .primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private static let parser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    static func date(_ s: String) -> Date? { parser.date(from: s) }
}

private struct ArchivedRow: View {
    let entry: CommentStore.Archived
    let comments: CommentThreads

    var body: some View {
        let thread = entry.thread
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.quote.map { "“\($0)”" } ?? "（无引文）")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(thread?.messages.last.map { "\($0.author)：\($0.text)" } ?? "")
                    .font(.system(size: 12))
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("重新打开") { comments.reopenArchived(entry) }
                .buttonStyle(CapsuleButtonStyle(primary: false))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}

private struct Disclosure: View {
    let symbol: String
    let title: String
    @Binding var open: Bool

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { open.toggle() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .bold))
                Text(title)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One an agent took out of the file.
private struct RemovedRow: View {
    let thread: KaniThread
    let comments: CommentThreads

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(thread.quote.map { "“\($0)”" } ?? "（无引文）")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(thread.messages.last.map { "\($0.author)：\($0.text)" } ?? "")
                    .font(.system(size: 12))
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("恢复") { comments.restore(thread) }
                .buttonStyle(CapsuleButtonStyle(primary: false))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}

private struct IconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct CapsuleButtonStyle: ButtonStyle {
    let primary: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: primary ? .semibold : .regular))
            .foregroundStyle(primary ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(Capsule().fill(primary ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(nsColor: Palette.fieldFill))))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}
