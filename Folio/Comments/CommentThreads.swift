import AppKit
import Observation

/// The comments of the file a pane shows (docs/editing-spec.md §4, docs/review-mode-spec.md):
/// read from its text (the buffer while there is one), shown on the page (in review mode) and in the right
/// column's 评论 card, and changed by writing the file. In reading mode a change is written at once, safely;
/// while the file is being edited it goes into the buffer as one undoable step and is saved with the rest.
@Observable
final class CommentThreads {
    private(set) var threads: [KaniThread] = []
    /// Handled with ✓ / 确认 and taken out of the file, newest first.
    private(set) var archived: [CommentStore.Archived] = []
    /// Messages read per thread.
    private(set) var seen: [String: Int] = [:]
    /// The thread to show (selected in inspector or clicked on page).
    var selected: String?
    /// The thread whose native in-page popover is currently open.
    private(set) var activePopoverID: String?
    private(set) var failure: String?
    /// Threads whose quote the page couldn't find: the text was edited since (原文已改动).
    private(set) var quoteMissing: Set<String> = []
    /// Threads that went from the file without Folio taking them out (an agent deleted the block): they can be
    /// put back. Only while the file stays open.
    private(set) var removed: [KaniThread] = []
    /// Live Agent working entries from the sidecar cache directory (never written into Markdown).
    private(set) var working: [CommentActivityStore.Entry] = []
    /// Snapshot taken right before the user copied comments to an Agent, for "查看改动".
    private(set) var reviewBaseline: Timeline.Baseline?

    @ObservationIgnored weak var pane: Pane?
    @ObservationIgnored let activity: CommentActivity
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var path: String?
    @ObservationIgnored private var lastText: String?
    /// Ids Folio itself is taking out of the file (✓, 确认, 删除): not reported as removed.
    @ObservationIgnored private var removing: Set<String> = []
    @ObservationIgnored private var activityToken: UUID?
    /// Per doc-level working session (`"<agent>@<startedAt>"`), threads already answered/marked done in this round
    /// stop inheriting the doc-level working indicator immediately (docs/review-mode-spec.md §3.4).
    @ObservationIgnored private var docCompletedThreads: [String: Set<String>] = [:]

    init(activity: CommentActivity = .shared) {
        self.activity = activity
    }

    /// Markdown only: in plain text an HTML comment means nothing.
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

    /// Toolbar / inspector dot lights up for unread replies OR `done` threads awaiting confirmation (§1.1, §4).
    var needsAttention: Bool { hasUnread || !pending.isEmpty }

    /// Active document-level working entries (`threadId == nil`), shown in TitleButton subtitle.
    var docWorking: [CommentActivityStore.Entry] {
        var seenAgents: Set<String> = []
        return working.filter { $0.threadId == nil && seenAgents.insert($0.agent.lowercased()).inserted }
    }

    /// Whether the document has changed since the last Prompt copy baseline.
    var hasChangesSinceBaseline: Bool {
        guard let baseline = reviewBaseline, let current = currentText else { return false }
        return LocalSnapshots.hash(current) != baseline.hash
    }

    private var currentText: String? {
        pane?.session?.text ?? pane?.document?.text ?? lastText
    }

    /// Agents currently working on `thread`: direct thread-level entries plus inherited doc-level entries
    /// (for still-open threads not yet answered in this round).
    func workingAgents(for thread: KaniThread) -> [CommentActivityStore.Entry] {
        var out: [CommentActivityStore.Entry] = []
        var seenAgents: Set<String> = []
        for entry in working {
            if entry.threadId == thread.id {
                if seenAgents.insert(entry.agent.lowercased()).inserted { out.append(entry) }
            } else if entry.threadId == nil && thread.status == .open {
                let key = Self.docKey(entry)
                if !(docCompletedThreads[key]?.contains(thread.id) ?? false),
                   seenAgents.insert(entry.agent.lowercased()).inserted {
                    out.append(entry)
                }
            }
        }
        return out
    }

    /// Per agent, not per `start`: running `start` again renews the entry, and the threads it already answered
    /// stay answered.
    private static func docKey(_ entry: CommentActivityStore.Entry) -> String {
        entry.agent.lowercased()
    }

    // MARK: Following the text

    /// A new file in the pane.
    func load(_ url: URL?) {
        unsubscribeActivity()
        fileURL = url
        path = url?.standardizedFileURL.path
        threads = []
        lastText = nil
        selected = nil
        activePopoverID = nil
        failure = nil
        quoteMissing = []
        removed = []
        removing = []
        working = []
        docCompletedThreads = [:]
        reviewBaseline = nil
        archived = path.map { CommentStore.archived($0) } ?? []
        seen = path.map { CommentStore.seen($0) } ?? [:]
        if let url, FileKind(url: url).isMarkdown {
            activityToken = activity.subscribe(url: url) { [weak self] entries in
                self?.activityChanged(entries)
            }
        }
    }

    func close() {
        unsubscribeActivity()
        working = []
        activePopoverID = nil
    }

    private func unsubscribeActivity() {
        if let token = activityToken {
            activity.unsubscribe(token)
            activityToken = nil
        }
    }

    private func activityChanged(_ entries: [CommentActivityStore.Entry]) {
        // An agent's answered threads are forgotten once its document-level entry is gone.
        let liveDocKeys = Set(entries.filter { $0.threadId == nil }.map(Self.docKey))
        docCompletedThreads = docCompletedThreads.filter { liveDocKeys.contains($0.key) }
        if entries != working {
            working = entries
            send()
        }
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
        let first = lastText == nil
        lastText = text
        let parsed = KaniFormat.parse(text).threads
        if !first {
            noteRemoved(from: threads, to: parsed)
            dismissWorkingIfAnswered(from: threads, to: parsed)
        }
        if parsed != threads { threads = parsed }
        send()
    }

    /// Ids can repeat (a block pasted twice, a git merge, `#A3F9` next to `#a3f9`): the first one is taken.
    nonisolated static func byID(_ threads: [KaniThread]) -> [String: KaniThread] {
        Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Auto-dismisses working entries when an external write adds a non-me reply or marks a thread `done` (§3.3, §3.4).
    private func dismissWorkingIfAnswered(from old: [KaniThread], to new: [KaniThread]) {
        guard let url = fileURL else { return }
        let oldByID = Self.byID(old)
        var anyAgentProgress = false
        var touched = false
        let activeDocs = working.filter { $0.threadId == nil }

        for t in new {
            let prev = oldByID[t.id]
            let becameDone = t.status == .done && prev?.status != .done
            let prevCount = prev?.messages.count ?? 0
            let hasNewAgentReply = t.messages.count > prevCount
                && t.messages[prevCount...].contains { $0.author != me }
            if becameDone || hasNewAgentReply {
                anyAgentProgress = true
                if working.contains(where: { $0.threadId == t.id }) {
                    CommentActivityStore.clearThread(file: url, threadId: t.id, root: activity.root)
                    touched = true
                }
                for doc in activeDocs {
                    let key = Self.docKey(doc)
                    var set = docCompletedThreads[key] ?? []
                    if set.insert(t.id).inserted {
                        docCompletedThreads[key] = set
                    }
                }
            }
        }

        if anyAgentProgress && new.allSatisfy({ $0.status != .open }) && !activeDocs.isEmpty {
            CommentActivityStore.clearDoc(file: url, root: activity.root)
            touched = true
        }
        if touched {
            working = CommentActivityStore.load(file: url, root: activity.root)
        }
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

    func setActivePopover(_ id: String?) {
        guard activePopoverID != id else { return }
        activePopoverID = id
        pane?.web.send(.setActiveComment(id))
    }

    /// Sends threads, participant authors, working indicators, and user avatar to the WebView.
    func send() {
        guard let pane else { return }
        let items: [[String: Any]] = available ? threads.map { t in
            var authors: [String] = []
            for m in t.messages where !authors.contains(m.author) {
                authors.append(m.author)
            }
            let workingList = workingAgents(for: t).map(\.agent)
            return [
                "id": t.id,
                "line": t.lines.lowerBound,
                "quote": t.quote ?? "",
                "count": t.messages.count,
                "unread": isUnread(t),
                "pending": t.status == .done,
                "authors": authors,
                "working": workingList,
                "me": me
            ]
        } : []
        pane.web.send(.setComments(items, userAvatar: CommentAvatars.userAvatarDataURL, active: activePopoverID))
    }

    func markRead(_ id: String) {
        guard let path, let t = threads.first(where: { $0.id == id }), isUnread(t) else { return }
        seen[id] = t.messages.count
        CommentStore.markSeen(id, count: t.messages.count, path: path)
        send()
    }

    /// A bubble/highlight clicked on the page: open native NSPopover near `rect`, or show inspector card as fallback.
    func show(_ id: String, rect: CGRect = .zero) {
        selected = id
        markRead(id)
        if let pane, !pane.showsEditor, !pane.showsDiff, rect != .zero {
            var r = rect
            let host = pane.web.view
            if !host.isFlipped { r.origin.y = host.bounds.height - r.maxY }
            CommentPopover.show(threadID: id, comments: self, relativeTo: r, of: host)
        } else {
            pane?.owner?.showComments(pane)
        }
    }

    // MARK: Actions

    /// A new thread on the block at source line `line`, about `quote` (text, image, or code block).
    func add(_ text: String, quote: String, line: Int, kind: KaniFormat.QuoteKind = .text,
             alt: String? = nil, filename: String? = nil, disambiguate: Bool = false, language: String? = nil) {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        let me = me, date = KaniFormat.timestamp()
        let q: String
        switch kind {
        case .text:
            q = KaniFormat.quote(quote)
        case .image:
            q = quote.hasPrefix("[图片:") ? quote : KaniFormat.imageQuote(alt: alt, filename: filename, disambiguate: disambiguate)
        case .code:
            q = quote.hasPrefix("[代码") ? quote : KaniFormat.codeQuote(language: language, code: quote)
        }
        var id = ""
        let ok = apply("评论") { text in
            id = KaniFormat.newID(taken: KaniFormat.ids(text))
            let t = KaniThread(id: id, status: .open, quote: q.isEmpty ? nil : q, messages: [.init(author: me, date: date, text: body)])
            return KaniFormat.adding(t, to: text, after: line)
        }
        if ok, let path, !id.isEmpty {
            seen[id] = 1
            CommentStore.markSeen(id, count: 1, path: path)
            // Creating a comment while review mode is off turns review mode on so the user sees it immediately (D2).
            if !Prefs.reviewMode {
                Prefs.reviewMode = true
                pane?.owner?.syncReviewMode()
            }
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
            if activePopoverID == id { setActivePopover(newID) }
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
            if activePopoverID == id { CommentPopover.close() }
        } else {
            removing.remove(id)
        }
    }

    /// Batch confirm all `done` threads in a single atomic file write + single SQLite transaction (§4 step 5).
    /// What is archived is each block as it was in the text it was taken out of (see `resolve`).
    @discardableResult
    func resolveAllDone() -> Bool {
        let done = pending
        guard let path, !done.isEmpty else { return false }
        var kept: [KaniThread] = []
        let ids = Set(done.map(\.id))
        removing.formUnion(ids)
        let ok = apply("全部确认") { text in
            let present = done.filter { Self.same($0, in: text) }
            let found = KaniFormat.parse(text).threads.filter { t in present.contains { $0.id == t.id } }
            var taken = KaniFormat.ids(text)
            kept = found.map { t in
                let full = KaniFormat.full(t, taken: taken)
                taken.insert(full.id)
                return full
            }
            return KaniFormat.removing(Set(present.map(\.id)), in: text)
        }
        if ok {
            CommentStore.archiveAll(kept, path: path)
            archived = CommentStore.archived(path)
            if let active = activePopoverID, ids.contains(active) { CommentPopover.close() }
            return true
        } else {
            removing.subtract(ids)
            return false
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
            if self.apply("删除评论", { text in KaniFormat.changing(id, in: text) { _ in nil } }) {
                if self.activePopoverID == id { CommentPopover.close() }
            } else {
                self.removing.remove(id)
            }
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

    /// Copies a short, structured prompt for one thread or all open threads to the pasteboard,
    /// auto-saving dirty edit buffers first and recording a forced baseline snapshot (§2, §4).
    @discardableResult
    func copyPrompt(threadID: String? = nil, language: Prefs.CommentPromptLanguage = Prefs.commentPromptLanguage,
                    snapshots: LocalSnapshots = .shared) -> Bool {
        guard let pane, let url = fileURL else { return false }
        if pane.isDirty {
            guard pane.save() else {
                failure = "文件尚未存储，无法拷贝给 Agent。"
                return false
            }
        }
        let targets: [KaniThread]
        let isSingle: Bool
        if let threadID {
            guard let t = threads.first(where: { $0.id == threadID }) else { return false }
            targets = [t]
            isSingle = true
        } else {
            targets = open
            isSingle = false
        }
        guard !targets.isEmpty,
              let prompt = CommentPrompt.build(fileURL: url, threads: targets, single: isSingle, language: language) else {
            return false
        }
        let text = currentText ?? ""
        let taken = Date.now
        reviewBaseline = Timeline.Baseline(hash: LocalSnapshots.hash(text), taken: taken)
        snapshots.note(url, text: text, force: true, pin: true, taken: taken)
        Pasteboard.copy(prompt)
        pane.owner?.showCopied(CommentPrompt.toast(for: targets, single: isSingle))
        return true
    }

    /// Opens Timeline comparing the recorded review baseline (or latest snapshot / Git HEAD) against current text.
    func showDiff() {
        CommentPopover.close()
        guard let pane else { return }
        pane.owner?.showReviewDiff(for: pane)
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
