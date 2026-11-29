import XCTest
@testable import Folio

/// Unit tests covering docs/review-mode-spec.md R1, R2, R3 acceptance criteria:
/// - KaniFormat head-tail anchor, image/code quotes, reopenLine, batch removal
/// - CommentPrompt (canonical paths, AGENTS.md/CLAUDE.md detection, zh-Hans/en, short blocks, >10 collapse, CLI hint)
/// - CommentActivityStore & CommentsCLI start/stop (no default pid, renewal, symlink hashing, concurrency, explicit pid liveness, timeout, file untouched)
/// - LocalSnapshots forced baseline no-coalesce protection
@MainActor
final class ReviewModeUnitTests: XCTestCase {
    let folder = TempFolder()

    // MARK: KaniFormat (§1.4)

    func testStructuredImageAndCodeQuotes() {
        XCTAssertEqual(KaniFormat.imageQuote(alt: "架构图", filename: "arch.png"), "[图片: 架构图]")
        XCTAssertEqual(KaniFormat.imageQuote(alt: "", filename: "arch.png"), "[图片: arch.png]")
        XCTAssertEqual(KaniFormat.imageQuote(alt: "截图", filename: "dark.png", disambiguate: true), "[图片: 截图 (dark.png)]")
        XCTAssertEqual(KaniFormat.imageQuote(alt: "", filename: "shot.png", disambiguate: true), "[图片: shot.png]")

        XCTAssertEqual(KaniFormat.codeQuote(language: "swift", code: "\n  func hello() -> Int {\n    return 1\n  }"), "[代码: swift func hello() -> Int {]")
        XCTAssertEqual(KaniFormat.codeQuote(language: nil, code: "echo hi"), "[代码: echo hi]")
        let longCode = String(repeating: "x", count: 90)
        let codeQ = KaniFormat.codeQuote(language: "typescript", code: longCode)
        XCTAssertLessThanOrEqual(codeQ.count, KaniFormat.quoteLimit)
        XCTAssertTrue(codeQ.hasPrefix("[代码: typescript "))
        XCTAssertTrue(codeQ.hasSuffix("]"))
    }

    func testReopenLineWithHeadTailAnchorAndBatchRemoval() {
        let doc = """
        ## 背景介绍

        第一段内容说明。

        最后一句总结在这里。

        <!-- kani #a1b2 done
        > 背景介绍 … 最后一句总结在这里。
        @ruru: 精简一下
        @claude: 已精简
        -->

        中间段落

        <!-- kani #c3d4 done
        > 中间段落
        @ruru: 改语气
        @claude: 已改
        -->

        尾声
        """
        XCTAssertEqual(KaniFormat.reopenLine(doc, quote: "背景介绍 … 最后一句总结在这里。", line: 0), 4)
        let strippedDone = KaniFormat.removing(["a1b2", "c3d4"], in: doc)
        XCTAssertEqual(strippedDone, "## 背景介绍\n\n第一段内容说明。\n\n最后一句总结在这里。\n\n中间段落\n\n尾声")
    }

    // MARK: CommentConvention & CommentPrompt (§2)

    func testConventionDetectsAgentsAndClaudeMd() throws {
        let dir = folder.url.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let doc = dir.appendingPathComponent("spec.md")
        try "# Spec\n".write(to: doc, atomically: true, encoding: .utf8)

        XCTAssertNil(CommentConvention.detect(for: doc))

        let claude = dir.appendingPathComponent("CLAUDE.md")
        try "# Rules\n\n\(CommentConvention.heading)\n".write(to: claude, atomically: true, encoding: .utf8)
        XCTAssertEqual(CommentConvention.detect(for: doc), "CLAUDE.md")

        let agents = dir.appendingPathComponent("AGENTS.md")
        try "<!-- kani #<id> open\n".write(to: agents, atomically: true, encoding: .utf8)
        XCTAssertEqual(CommentConvention.detect(for: doc), "AGENTS.md", "AGENTS.md checked before CLAUDE.md")
    }

    func testPromptMatrixLanguagesConventionsShortAndCollapse() {
        let path = "/Users/ruru/Developer/personal/Folio/docs/editing-spec.md"
        let t1 = KaniThread(id: "a3f9", status: .open, quote: "q1", messages: [.init(author: "ruru", date: nil, text: "fix")], lines: 5..<8)
        let t2 = KaniThread(id: "b2c1", status: .open, quote: "q2", messages: [.init(author: "ruru", date: nil, text: "fix")], lines: 12..<15)
        let shortT = KaniThread(id: "~41", status: .open, quote: nil, messages: [.init(author: "未知", date: nil, text: "改这里")], lines: 41..<42, short: true)
        let doneT = KaniThread(id: "dddd", status: .done, quote: "done", messages: [.init(author: "claude", date: nil, text: "ok")], lines: 50..<53)

        // Document-level ignores `done` threads
        let docURL = URL(fileURLWithPath: path)
        let openOnly = CommentPrompt.build(fileURL: docURL, threads: [t1, doneT], single: false, language: .zhHans, conventionFile: "AGENTS.md", cliInstalled: false)
        XCTAssertEqual(openOnly, "处理 \(path) 里的 kani 评论 #a3f9，改完后回复并标为 done（约定见 AGENTS.md 的「文档里的评论（kani）」）。")
        XCTAssertFalse(openOnly?.contains("dddd") ?? true)

        // Multi + short block + CLAUDE.md + CLI installed (zh-Hans)
        let zhMulti = CommentPrompt.build(path: path, threads: [t1, t2, shortT], single: false, language: .zhHans, conventionFile: "CLAUDE.md", cliInstalled: true)
        XCTAssertEqual(zhMulti, """
        处理 \(path) 里的 3 条 kani 评论（#a3f9、#b2c1、第 42 行），改完后回复对应评论并标为 done（约定见 CLAUDE.md 的「文档里的评论（kani）」）。
        开始前可运行 `folio comments start \(path) --as <你的名字>` 标记处理中。
        """)

        // Single regular + CLI installed includes thread id
        let zhSingle = CommentPrompt.build(path: path, threads: [t1], single: true, language: .zhHans, conventionFile: "AGENTS.md", cliInstalled: true)
        XCTAssertEqual(zhSingle, """
        处理 \(path) 里的 kani 评论 #a3f9，改完后回复并标为 done（约定见 AGENTS.md 的「文档里的评论（kani）」）。
        开始前可运行 `folio comments start \(path) a3f9 --as <你的名字>` 标记处理中。
        """)

        // Single short block + CLI installed omits id (doc-level)
        let zhShort = CommentPrompt.build(path: path, threads: [shortT], single: true, language: .zhHans, conventionFile: "AGENTS.md", cliInstalled: true)
        XCTAssertEqual(zhShort, """
        处理 \(path) 里第 42 行的 kani 评论，改完后回复并标为 done（约定见 AGENTS.md 的「文档里的评论（kani）」）。
        开始前可运行 `folio comments start \(path) --as <你的名字>` 标记处理中。
        """)

        // No convention embeds minimal full rules including escaping
        let zhNoConv = CommentPrompt.build(path: path, threads: [t1, t2], single: false, language: .zhHans, conventionFile: nil, cliInstalled: false)
        XCTAssertTrue(zhNoConv?.contains("--\\>") == true)
        XCTAssertTrue(zhNoConv?.contains("不要删除评论块") == true)

        // > 10 open comments collapses list (both zh-Hans and English)
        let many = (0..<14).map { i in
            KaniThread(id: String(format: "a%03d", i), status: .open, quote: nil, messages: [.init(author: "ruru", date: nil, text: "x")], lines: i..<(i + 1))
        }
        let zhMany = CommentPrompt.build(path: path, threads: many, single: false, language: .zhHans, conventionFile: "AGENTS.md", cliInstalled: false)
        XCTAssertEqual(zhMany, "处理 \(path) 里的全部 14 条 open 的 kani 评论，改完后逐条回复并标为 done（约定见 AGENTS.md 的「文档里的评论（kani）」）。")

        let enMany = CommentPrompt.build(path: path, threads: many, single: false, language: .en, conventionFile: "AGENTS.md", cliInstalled: false)
        XCTAssertEqual(enMany, "Address all 14 open kani comments in \(path), then reply to each and mark them done (see \"文档里的评论（kani）\" in AGENTS.md).")

        // English multi + short + no convention + CLI installed
        let enNoConv = CommentPrompt.build(path: path, threads: [t1, shortT], single: false, language: .en, conventionFile: nil, cliInstalled: true)
        XCTAssertEqual(enNoConv, """
        Address the 2 open kani comments (#a3f9, line 42) in \(path).
        Convention: `<!-- kani #id open ... -->` blocks are comments; after updating the text, append `@<your-name>: <reply>` before `-->` (don't start continuation lines with `@` or `>`, escape `-->` as `--\\>`) and change `open` to `done` without deleting the block.
        Before starting, run `folio comments start \(path) --as <your-name>` to show working status.
        """)
    }

    func testCanonicalPathResolvesSymlinks() throws {
        let realFile = folder.write("real.md", "# Hi\n")
        let link = folder.url.appendingPathComponent("link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realFile)
        XCTAssertEqual(CommentPrompt.canonicalPath(for: link), CommentPrompt.canonicalPath(for: realFile))
    }

    // MARK: CommentActivityStore & CLI start/stop (§3)

    func testActivityCLIStartStopRenewalSymlinkAndFileUntouched() throws {
        let activityRoot = folder.url.appendingPathComponent("activity", isDirectory: true)
        let original = "正文\n\n<!-- kani #a3f9 open\n> 正文\n@ruru: 改一下\n-->\n\n<!-- kani: 简写 -->\n"
        let doc = folder.write("doc.md", original)
        let symlink = folder.url.appendingPathComponent("doc-link.md")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: doc)

        func cli(_ args: String...) -> (Int32, CommentsCLI.Output) {
            var out = CommentsCLI.Output()
            let code = CommentsCLI.run(args, cwd: folder.url, environment: [:], activityRoot: activityRoot, output: &out)
            return (code, out)
        }

        // Start thread-level without --pid -> pid is nil, does not self-expire, file bytes untouched
        XCTAssertEqual(cli("start", "doc.md", "a3f9", "--as", "claude").0, 0)
        XCTAssertEqual(try String(contentsOf: doc, encoding: .utf8), original)
        let first = CommentActivityStore.load(file: symlink, root: activityRoot)
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first[0].agent, "claude")
        XCTAssertEqual(first[0].threadId, "a3f9")
        XCTAssertNil(first[0].pid)

        // Start doc-level via short-form ~8 maps to nil (doc-level) and coexists with another agent
        XCTAssertEqual(cli("start", "doc-link.md", "~8", "--as", "claude").0, 0)
        XCTAssertEqual(cli("start", "doc.md", "a3f9", "--as", "codex").0, 0)
        let multi = CommentActivityStore.load(file: doc, root: activityRoot)
        XCTAssertEqual(multi.count, 3)

        // Renewing overwrites startedAt
        let later = Date.now.addingTimeInterval(30)
        _ = CommentActivityStore.start(file: doc, agent: "claude", threadId: "a3f9", now: later, root: activityRoot)
        let renewed = CommentActivityStore.load(file: doc, now: later, root: activityRoot)
        XCTAssertEqual(renewed.first { $0.agent == "claude" && $0.threadId == "a3f9" }?.startedAt, later.timeIntervalSince1970)

        // CLI reply clears thread-level marker for a3f9, keeps doc-level marker intact
        XCTAssertEqual(cli("reply", "doc.md", "a3f9", "改好了", "--as", "claude").0, 0)
        let afterReply = CommentActivityStore.load(file: doc, now: later, root: activityRoot)
        XCTAssertEqual(afterReply.count, 1)
        XCTAssertNil(afterReply[0].threadId)
        XCTAssertEqual(afterReply[0].agent, "claude")

        // CLI stop without id clears all entries for that agent
        _ = cli("start", "doc.md", "b2c1", "--as", "claude")
        _ = cli("start", "doc.md", "b2c1", "--as", "codex")
        XCTAssertEqual(cli("stop", "doc.md", "--as", "claude").0, 0)
        let afterStop = CommentActivityStore.load(file: doc, now: later, root: activityRoot)
        XCTAssertEqual(afterStop.map(\.agent), ["codex"])
    }

    func testStopTakesOnlyThatAgentAndNamesNeverShareAFile() throws {
        let root = folder.url.appendingPathComponent("activity-names", isDirectory: true)
        let doc = folder.write("names.md", "x\n")
        for agent in ["claude", "claude-code", "小明", "小红"] {
            XCTAssertNotNil(CommentActivityStore.start(file: doc, agent: agent, threadId: nil, root: root))
            XCTAssertNotNil(CommentActivityStore.start(file: doc, agent: agent, threadId: "a3f9", root: root))
        }
        XCTAssertNotEqual(CommentActivityStore.slug("小明"), CommentActivityStore.slug("小红"))
        XCTAssertEqual(CommentActivityStore.slug("Claude"), "claude")
        XCTAssertEqual(CommentActivityStore.load(file: doc, root: root).count, 8)

        CommentActivityStore.stop(file: doc, agent: "claude", threadId: nil, root: root)
        CommentActivityStore.stop(file: doc, agent: "小明", threadId: nil, root: root)
        XCTAssertEqual(Set(CommentActivityStore.load(file: doc, root: root).map(\.agent)), ["claude-code", "小红"])
        CommentActivityStore.stop(file: doc, agent: "claude-code", threadId: nil, root: root)
        CommentActivityStore.stop(file: doc, agent: "小红", threadId: nil, root: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: CommentActivityStore.directory(for: doc, root: root).path), "empty, removed")
    }

    func testPromptQuotesPathsTheShellWouldExpand() {
        let t = KaniThread(id: "a3f9", status: .open, quote: "q", messages: [.init(author: "ruru", date: nil, text: "fix")], lines: 0..<3)
        let prompt = CommentPrompt.build(path: "/Users/me/{draft,final}/x.md", threads: [t], single: true, language: .en,
                                         conventionFile: nil, cliInstalled: true) ?? ""
        XCTAssertTrue(prompt.contains("folio comments start '/Users/me/{draft,final}/x.md' a3f9"), prompt)
    }

    func testThePinnedBaselineOutlivesTheLimits() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func r(_ hash: String, _ age: TimeInterval, pinned: Bool = false, size: Int = 10) -> LocalSnapshots.Record {
            LocalSnapshots.Record(path: "/a.md", hash: hash, taken: now.addingTimeInterval(-age), size: size, added: 0, removed: 0, pinned: pinned)
        }
        let records = [r("new", 0), r("mid", 10), r("base", 20, pinned: true), r("old", 30)]
        XCTAssertEqual(Set(LocalSnapshots.expired(records, now: now, perFile: 1).map(\.hash)), ["mid", "old"])
        XCTAssertEqual(Set(LocalSnapshots.expired(records, now: now, maxBytes: 15).map(\.hash)), ["mid", "old"])
    }

    func testActivityExplicitPIDLivenessAndTimeout() throws {
        let activityRoot = folder.url.appendingPathComponent("activity-pid", isDirectory: true)
        let doc = folder.write("pid.md", "# Test\n")

        // Current process PID stays alive
        let myPID = ProcessInfo.processInfo.processIdentifier
        _ = CommentActivityStore.start(file: doc, agent: "claude", threadId: "a1b2", pid: myPID, root: activityRoot)
        XCTAssertEqual(CommentActivityStore.load(file: doc, root: activityRoot).count, 1)

        // Spawn a short-lived child process, wait for it to exit, verify dead PID gets pruned
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try child.run()
        child.waitUntilExit()
        let deadPID = child.processIdentifier
        _ = CommentActivityStore.start(file: doc, agent: "codex", threadId: "c3d4", pid: deadPID, root: activityRoot)
        let active = CommentActivityStore.load(file: doc, root: activityRoot)
        XCTAssertEqual(active.map(\.agent), ["claude"], "dead explicit PID entry must be pruned")

        // Timeout > 600s prunes entry even without PID
        let old = Date.now.addingTimeInterval(-601)
        _ = CommentActivityStore.start(file: doc, agent: "gemini", threadId: nil, pid: nil, now: old, root: activityRoot)
        XCTAssertFalse(CommentActivityStore.load(file: doc, root: activityRoot).contains { $0.agent == "gemini" })
    }

    // MARK: LocalSnapshots Forced Baseline Protection (§4)

    func testForcedBaselineSnapshotIsProtectedFromCoalescing() async throws {
        let dbURL = folder.url.appendingPathComponent("snap.sqlite")
        let snapDir = folder.url.appendingPathComponent("snaps", isDirectory: true)
        let store = Store(url: dbURL)
        let snapshots = LocalSnapshots(store: store, folder: snapDir)
        let doc = folder.write("draft.md", "v1\n")

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        await snapshots.record(doc, text: "v1\n", now: t0, force: false)
        await snapshots.record(doc, text: "v2\n", now: t0.addingTimeInterval(10), force: false)
        // Forced baseline at t+20s must NOT overwrite v2 (even within 60s)
        await snapshots.record(doc, text: "baseline\n", now: t0.addingTimeInterval(20), pin: true)
        // Normal agent write at t+30s must NOT overwrite the pinned baseline
        await snapshots.record(doc, text: "after-agent\n", now: t0.addingTimeInterval(30), force: false)

        let list = snapshots.list(doc.standardizedFileURL.path)
        let contents = list.compactMap { snapshots.content(hash: $0.hash) }
        XCTAssertTrue(contents.contains("baseline\n"), "forced baseline must survive subsequent writes within 60s")
        XCTAssertTrue(contents.contains("v2\n"), "forced baseline must not delete prior snapshot")
        XCTAssertEqual(contents.first, "after-agent\n")
        XCTAssertTrue(list.first { snapshots.content(hash: $0.hash) == "baseline\n" }?.pinned == true)
    }
}

/// Core end-to-end review loop (AGENTS.md: 1 core happy-path E2E):
/// review mode -> multi-comment (including codeblock) -> copy prompt (auto-save + baseline) ->
/// doc-level working -> per-thread auto-dismiss on Agent reply/done -> baseline diff -> batch confirm -> archive & reopen.
@MainActor
final class ReviewModeEndToEndTests: XCTestCase {
    let folder = TempFolder()
    private var controller: ReaderWindowController?

    override func setUp() async throws {
        Prefs.reviewMode = false
    }

    override func tearDown() async throws {
        CommentPopover.close()
        CommentComposer.close()
        Prefs.reviewMode = false
        controller?.model.discardAll()
        controller?.close()
        controller = nil
        WelcomeWindowController.close()
    }

    func testFullAgentReviewLoop() async throws {
        let initial = """
        # 设计方案

        这里是一段需要核对的说明文字。

        ```swift
        func compute() -> Int { 42 }
        ```

        尾声内容。
        """
        let url = folder.write("design.md", initial)

        let model = ReaderModel(url: url)
        let controller = ReaderWindowController(model: model)
        controller.showWindow(nil)
        self.controller = controller
        await waitUntil("loaded") { model.content == .text }

        // CommentActivity.shared writes under a throwaway root in tests (CommentActivityStore.defaultRoot).
        let comments = model.focused.comments
        model.toggleReviewMode()
        XCTAssertTrue(model.reviewMode)

        // Add 2 comments: 1 prose + 1 codeblock (compute current codeblock line after inserting the first comment)
        comments.add("请补充边界条件", quote: "需要核对的说明文字", line: 2)
        let afterFirst = try String(contentsOf: url, encoding: .utf8)
        let codeLine = try XCTUnwrap(KaniFormat.lines(afterFirst).firstIndex { $0.hasPrefix("```swift") })
        comments.add("这里改成常量", quote: "func compute() -> Int { 42 }", line: codeLine, kind: .code, language: "swift")
        XCTAssertEqual(comments.open.count, 2)
        let id1 = comments.open[0].id
        let id2 = comments.open[1].id
        XCTAssertEqual(comments.open[1].quote, "[代码: swift func compute() -> Int { 42 }]")

        await waitUntil("both marks and pins rendered") {
            (await model.web.evaluate("document.querySelectorAll('.kani-pin').length === 2 && document.querySelectorAll('.kani-mark-el').length === 1") as? Bool) == true
        }

        // Copy prompt to pasteboard & record forced baseline snapshot
        XCTAssertTrue(comments.copyPrompt(language: .zhHans))
        XCTAssertNotNil(comments.reviewBaseline)
        let pasted = NSPasteboard.general.string(forType: .string) ?? ""
        XCTAssertTrue(pasted.contains(CommentPrompt.canonicalPath(for: url)))
        XCTAssertTrue(pasted.contains("#\(id1)"))
        XCTAssertTrue(pasted.contains("#\(id2)"))
        await LocalSnapshots.shared.settle()

        // Simulate CLI doc-level `start` -> both open threads inherit working
        _ = CommentActivityStore.start(file: url, agent: "claude", threadId: nil)
        CommentActivity.shared.refreshAll()
        await waitUntil("working propagated to both threads") {
            comments.docWorking.count == 1 &&
            comments.workingAgents(for: comments.open[0]).count == 1 &&
            comments.workingAgents(for: comments.open[1]).count == 1
        }

        // Agent asks back on thread #2 without marking it done -> it leaves working, and stays out after the agent
        // renews its document-level `start`.
        let asked = try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(of: "这里改成常量\n-->", with: "这里改成常量\n@claude: 改成哪个名字？\n-->")
        folder.replaceAtomically("design.md", asked)
        await waitUntil("question read") { comments.open.first { $0.id == id2 }?.messages.count == 2 }
        let question = try XCTUnwrap(comments.open.first { $0.id == id2 })
        XCTAssertTrue(comments.workingAgents(for: question).isEmpty, "answered, though still open")
        XCTAssertEqual(comments.workingAgents(for: try XCTUnwrap(comments.open.first { $0.id == id1 })).map(\.agent), ["claude"])
        let firstStart = comments.docWorking.first?.startedAt
        _ = CommentActivityStore.start(file: url, agent: "claude", threadId: nil, now: .now.addingTimeInterval(1))
        CommentActivity.shared.refreshAll()
        await waitUntil("renewed") { comments.docWorking.count == 1 && comments.docWorking.first?.startedAt != firstStart }
        XCTAssertTrue(comments.workingAgents(for: question).isEmpty, "a renewed start doesn't bring it back")

        // Agent answers and marks ONLY thread #1 done -> thread #1 drops working
        let diskAfter1 = asked
            .replacingOccurrences(of: "这里是一段需要核对的说明文字。", with: "这里是一段已补充边界条件的说明文字。")
            .replacingOccurrences(of: "<!-- kani #\(id1) open", with: "<!-- kani #\(id1) done")
            .replacingOccurrences(of: "请补充边界条件\n-->", with: "请补充边界条件\n@claude: 已补充。\n-->")
        folder.replaceAtomically("design.md", diskAfter1)
        await waitUntil("thread 1 marked done") {
            comments.pending.count == 1 && comments.open.count == 1
        }
        XCTAssertTrue(comments.needsAttention)
        XCTAssertTrue(comments.workingAgents(for: comments.pending[0]).isEmpty, "done thread leaves working immediately")

        // Agent finishes thread #2 -> all threads done -> doc-level working auto-cleared!
        let diskAfter2 = diskAfter1
            .replacingOccurrences(of: "<!-- kani #\(id2) open", with: "<!-- kani #\(id2) done")
            .replacingOccurrences(of: "改成哪个名字？\n-->", with: "改成哪个名字？\n@claude: 已改。\n-->")
        folder.replaceAtomically("design.md", diskAfter2)
        await waitUntil("all done and doc working cleared") {
            comments.pending.count == 2 && comments.docWorking.isEmpty
        }

        // "查看改动" opens Timeline and selects the review baseline diff
        let baseline = try XCTUnwrap(comments.reviewBaseline)
        comments.showDiff()
        await waitUntil("timeline diff opened against baseline") {
            model.focused.timeline?.showingDiff == true && model.focused.timeline?.selected?.origin == .snapshot(baseline.hash)
        }
        model.focused.timeline?.closeDiff()

        // Batch confirm all done comments in a single write
        XCTAssertTrue(comments.resolveAllDone())
        XCTAssertTrue(comments.threads.isEmpty)
        XCTAssertEqual(comments.archived.count, 2)
        let finalText = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(finalText.contains("<!-- kani"))
        XCTAssertTrue(finalText.contains("已补充边界条件的说明文字"))

        CommentActivityStore.stop(file: url, agent: "claude", threadId: nil)
    }

    func testCopyPromptAutoSavesDirtyEditorAndResolveAllDoneIsOneUndoStep() async throws {
        let doc = """
        第一段

        <!-- kani #aa11 done
        > 第一段
        @ruru: 改1
        @claude: 好1
        -->

        第二段

        <!-- kani #bb22 done
        > 第二段
        @ruru: 改2
        @claude: 好2
        -->

        第三段

        <!-- kani #cc33 open
        > 第三段
        @ruru: 待改
        -->
        """
        let url = folder.write("edit-review.md", doc)
        let model = ReaderModel(url: url)
        let controller = ReaderWindowController(model: model)
        controller.showWindow(nil)
        self.controller = controller
        await waitUntil("loaded") { model.content == .text }

        // Enter source editing, make an edit, then copyPrompt -> auto-saves dirty buffer first
        model.toggleSource()
        await waitUntil("editor") { model.focused.showsEditor }
        let session = try XCTUnwrap(model.focused.session)
        session.editor.textView.setSelectedRange(NSRange(location: 0, length: 0))
        session.editor.textView.insertText("新增前缀 ", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(model.focused.isDirty)

        XCTAssertTrue(model.focused.comments.copyPrompt())
        XCTAssertFalse(model.focused.isDirty, "copyPrompt must auto-save dirty edit buffer")
        XCTAssertTrue((try String(contentsOf: url, encoding: .utf8)).hasPrefix("新增前缀 "))

        // Batch confirm in editing mode -> single undo step
        XCTAssertTrue(model.focused.comments.resolveAllDone())
        XCTAssertEqual(model.focused.comments.pending.count, 0)
        XCTAssertEqual(model.focused.comments.open.count, 1)
        session.editor.textView.undoManager?.undo()
        model.focused.comments.refresh(session.text)
        XCTAssertEqual(model.focused.comments.pending.count, 2, "single undo restores all batch-confirmed threads")
    }
}
