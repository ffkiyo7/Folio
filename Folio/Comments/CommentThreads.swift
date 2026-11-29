import AppKit
import Observation

/// The comments of the file a pane shows (docs/editing-spec.md §4): read from its text (the buffer while there is
/// one), shown on the page and in the right column's 评论 card, and changed by writing the file. In reading mode a
/// change is written at once, safely (§4.5); while the file is being edited it goes into the buffer as one undoable
/// step and is saved with the rest.
@Observable
final class CommentThreads {
    private(set) var threads: [KaniThread] = []
    /// Handled with ✓ and taken out of the file, newest first.
    private(set) var archived: [CommentStore.Archived] = []
    /// Messages read per thread.
    private(set) var seen: [String: Int] = [:]
    /// The thread to show (a bubble on the page was clicked).
    var selected: String?
    private(set) var failure: String?
    /// Threads whose quote the page couldn't find: the text was edited since (原文已改动).
    private(set) var quoteMissing: Set<String> = []
    /// Threads that went from the file without Folio taking them out (an agent deleted the block): they can be
    /// put back. Only while the file stays open.
    private(set) var removed: [KaniThread] = []

    @ObservationIgnored weak var pane: Pane?
    @ObservationIgnored private var path: String?
    @ObservationIgnored private var lastText: String?
    /// Ids Folio itself is taking out of the file (✓, 删除): not reported as removed.
    @ObservationIgnored private var removing: Set<String> = []

    /// Markdown only: in plain text an HTML comment means nothing (D8).
    var available: Bool {
        guard let pane else { return false }
        return pane.kind.isMarkdown && (pane.content == .text || pane.content == .empty)
    }

    var open: [KaniThread] { threads.filter { $0.status == .open } }
    /// Marked done by an agent: waiting for 确认.
    var pending: [KaniThread] { threads.filter { $0.status == .done } }

    var me: String { Prefs.commentAuthor }

    func isUnread(_ t: KaniThread) -> Bool {
        guard let last = t.lastAuthor, last != me else { return false }
        return (seen[t.id] ?? 0) < t.messages.count
    }

    var hasUnread: Bool { threads.contains(where: isUnread) }

    // MARK: Following the text

    /// A new file in the pane.
    func load(_ url: URL?) {
        path = url?.standardizedFileURL.path
        threads = []
        lastText = nil
        selected = nil
        failure = nil
        quoteMissing = []
        removed = []
        removing = []
        archived = path.map { CommentStore.archived($0) } ?? []
        seen = path.map { CommentStore.seen($0) } ?? [:]
    }

    /// The text changed (a render, the buffer): the threads are read again and the page is told.
    func refresh(_ text: String) {
        // The page's text keeps the file's line breaks; the buffer's and what `apply` writes are "\n".
        let text = TextFormat.normalize(text)
        guard available else {
            if !threads.isEmpty { threads = [] }
            send()
            return
        }
        guard text != lastText else { return }
        lastText = text
        let first = lastText == nil
        lastText = text
        let parsed = KaniFormat.parse(text).threads
        if !first { noteRemoved(from: threads, to: parsed) }
        if parsed != threads { threads = parsed }
        send()
    }

    /// Short blocks (`<!-- kani: … -->`) have no id of their own, so they aren't followed.
    private func noteRemoved(from old: [KaniThread], to new: [KaniThread]) {
        let now = Set(new.map(\.id))
        let gone = old.filter { !$0.id.hasPrefix("~") && !now.contains($0.id) && !removing.contains($0.id) }
        removing.subtract(old.map(\.id).filter { !now.contains($0) })
        let back = removed.filter { now.contains($0.id) }
        if !gone.isEmpty || !back.isEmpty {
            removed = removed.filter { !now.contains($0.id) } + gone.filter { g in !removed.contains { $0.id == g.id } }
        }
    }

    func placed(missing: [String]) {
        let set = Set(missing)
        if set != quoteMissing { quoteMissing = set }
    }

    /// Where the page underlines and puts the bubbles.
    func send() {
        guard let pane else { return }
        let items: [[String: Any]] = available ? threads.map { t in
            ["id": t.id, "line": t.lines.lowerBound, "quote": t.quote ?? "", "count": t.messages.count,
             "unread": isUnread(t), "pending": t.status == .done]
        } : []
        pane.web.send(.setComments(items))
    }

    func markRead(_ id: String) {
        guard let path, let t = threads.first(where: { $0.id == id }), isUnread(t) else { return }
        seen[id] = t.messages.count
        CommentStore.markSeen(id, count: t.messages.count, path: path)
        send()
    }

    /// A bubble on the page: the card shows the thread.
    func show(_ id: String) {
        selected = id
        markRead(id)
        pane?.owner?.showComments(pane)
    }

    // MARK: Actions

    /// A new thread on the block at source line `line`, about `quote`.
    func add(_ text: String, quote: String, line: Int) {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        let me = me, date = KaniFormat.timestamp()
        let q = KaniFormat.quote(quote)
        var id = ""
        apply("评论") { text in
            id = KaniFormat.newID(taken: KaniFormat.ids(text))
            let t = KaniThread(id: id, status: .open, quote: q.isEmpty ? nil : q, messages: [.init(author: me, date: date, text: body)])
            return KaniFormat.adding(t, to: text, after: line)
        }
        if let path, !id.isEmpty {
            seen[id] = 1
            CommentStore.markSeen(id, count: 1, path: path)
        }
    }

    func reply(_ id: String, _ text: String) {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        let me = me, date = KaniFormat.timestamp()
        var newID = id
        apply("回复") { text in
            KaniFormat.changing(id, in: text) { t in
                var t = KaniFormat.full(t, taken: KaniFormat.ids(text))
                newID = t.id
                t.messages.append(.init(author: me, date: date, text: body))
                return t
            }
        }
        if let path, let t = threads.first(where: { $0.id == newID }) {
            seen[newID] = t.messages.count
            CommentStore.markSeen(newID, count: t.messages.count, path: path)
            if selected == id { selected = newID }
            send()
        }
    }

    /// ✓ (and 确认 for one an agent marked done): out of the file, into the archive.
    /// What is archived is the block as it was in the text it was taken out of, so a reply written on disk just
    /// before (and not yet read) is kept with it.
    func resolve(_ id: String) {
        guard let path, let t = threads.first(where: { $0.id == id }) else { return }
        var kept: KaniThread?
        removing.insert(id)
        let ok = apply("标记已处理") { text in
            kept = nil
            guard Self.same(t, in: text) else { return nil }
            return KaniFormat.changing(id, in: text) { found in
                kept = KaniFormat.full(found, taken: KaniFormat.ids(text))
                return nil
            }
        }
        if ok, let kept {
            CommentStore.archive(kept, path: path)
            archived = CommentStore.archived(path)
        } else {
            removing.remove(id)
        }
    }

    /// Whether `text` still has thread `t`. A short block's id is its line, which another block can be at once the
    /// text changed: it counts only when it still says what it said.
    nonisolated static func same(_ t: KaniThread, in text: String) -> Bool {
        guard let found = KaniFormat.parse(text).threads.first(where: { $0.id == t.id }) else { return false }
        return !t.id.hasPrefix("~") || (found.quote == t.quote && found.messages.starts(with: t.messages))
    }

    /// 重新打开 on one an agent marked done: back to open.
    func reopen(_ id: String) {
        apply("重新打开") { text in
            KaniFormat.changing(id, in: text) { t in
                var t = t
                t.status = .open
                return t
            }
        }
    }

    /// 重新打开 on an archived thread: written back where it was, as near as can be found.
    func reopenArchived(_ entry: CommentStore.Archived) {
        guard let path, var t = entry.thread else { return }
        t.status = .open
        let ok = apply("重新打开") { text in
            if KaniFormat.ids(text).contains(t.id) { t.id = KaniFormat.newID(taken: KaniFormat.ids(text)) }
            return KaniFormat.adding(t, to: text, after: KaniFormat.reopenLine(text, quote: t.quote, line: entry.line))
        }
        if ok {
            CommentStore.unarchive(entry.id, path: path)
            archived = CommentStore.archived(path)
        }
    }

    /// 删除…: gone from the file, not archived. Asked first.
    func delete(_ id: String) {
        let alert = NSAlert()
        alert.messageText = "要删除这条讨论吗？"
        alert.informativeText = "整条讨论会从文件里删掉，不会存档。"
        alert.addButton(withTitle: "删除")
        alert.addButton(withTitle: "取消")
        alert.buttons[0].hasDestructiveAction = true
        let go: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            self.removing.insert(id)
            if !self.apply("删除评论", { text in KaniFormat.changing(id, in: text) { _ in nil } }) { self.removing.remove(id) }
        }
        if let window = pane?.owner?.window {
            alert.beginSheetModal(for: window) { response in MainActor.assumeIsolated { go(response) } }
        } else {
            go(alert.runModal())
        }
    }

    /// 恢复 on one an agent took out of the file: written back after the block its quote is in.
    func restore(_ t: KaniThread) {
        let line = t.lines.lowerBound
        apply("恢复评论") { text in
            var t = t
            if KaniFormat.ids(text).contains(t.id) { t.id = KaniFormat.newID(taken: KaniFormat.ids(text)) }
            return KaniFormat.adding(t, to: text, after: KaniFormat.reopenLine(text, quote: t.quote, line: max(0, line - 1)))
        }
    }

    func copy(_ id: String) {
        guard let t = threads.first(where: { $0.id == id }) else { return }
        let lines = [t.quote.map { "> " + $0 }].compactMap { $0 } + t.messages.map { "\($0.author)：\($0.text)" }
        Pasteboard.copy(lines.joined(separator: "\n"))
        pane?.owner?.showCopied("已拷贝讨论")
    }

    func dismissFailure() { failure = nil }

    // MARK: Writing

    /// Applies `change` to the newest text: the buffer while the file is being edited, else the file on disk,
    /// written safely (a change on disk meanwhile is read and the change made on it instead).
    @discardableResult
    private func apply(_ action: String, _ change: (String) -> String?) -> Bool {
        guard let pane, let document = pane.document else { return false }
        failure = nil
        if let session = pane.session {
            guard let new = change(session.text), new != session.text else { return false }
            session.editor.replaceAll(with: new, actionName: action)
            refresh(new)
            pane.commentsChangedBuffer()
            return true
        }
        var base = TextFormat.normalize(document.text)
        for _ in 0..<3 {
            guard let new = change(base) else { return false }
            do {
                switch try SafeWriter.save(new, format: document.format, to: document.url, baseHash: textHash(base)) {
                case .saved(let hash):
                    document.adopt(new, hash: hash)
                    pane.commentsWritten(new)
                    return true
                case .changedOnDisk(let disk):
                    base = TextFormat.normalize(disk)
                }
            } catch {
                failure = error.message
                return false
            }
        }
        failure = "文件一直在被改写，稍后再试。"
        return false
    }
}
