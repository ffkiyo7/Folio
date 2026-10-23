import XCTest
@testable import Folio

final class LineDiffTests: XCTestCase {
    private func lines(_ s: String) -> [Substring] { LineDiff.lines(s) }

    /// Applying the ops to the old lines gives the new ones.
    private func check(_ old: String, _ new: String, file: StaticString = #filePath, line: UInt = #line) {
        let a = lines(old), b = lines(new)
        let ops = LineDiff.ops(a, b)
        var rebuilt: [Substring] = []
        var nextOld = 0, nextNew = 0
        for op in ops {
            switch op {
            case .same(let i, let j):
                XCTAssertEqual(a[i], b[j], file: file, line: line)
                XCTAssertEqual(i, nextOld, file: file, line: line)
                nextOld = i + 1
                rebuilt.append(b[j])
                nextNew = j + 1
            case .delete(let i):
                XCTAssertEqual(i, nextOld, file: file, line: line)
                nextOld = i + 1
            case .insert(let j):
                XCTAssertEqual(j, nextNew, file: file, line: line)
                nextNew = j + 1
                rebuilt.append(b[j])
            }
        }
        XCTAssertEqual(rebuilt, b, file: file, line: line)
        XCTAssertEqual(nextOld, a.count, file: file, line: line)
    }

    func testOpsRebuildTheNewText() {
        check("a\nb\nc", "a\nb\nc")
        check("", "x\ny")
        check("x\ny", "")
        check("a\nb\nc\nd", "a\nB\nc\nd\ne")
        check("one\ntwo\nthree\nfour\nfive", "zero\none\nthree\nfive\nsix")
        check("a\na\nb\na", "b\na\na\na")
        XCTAssertEqual(lines("a\nb\n"), ["a", "b"], "a final newline doesn't start a line")
        XCTAssertEqual(lines("a\r\nb"), ["a", "b"])
    }

    func testShortestScriptAndRows() {
        let ops = LineDiff.ops(lines("# T\n\nold line\nkeep\ngone"), lines("# T\n\nnew line\nkeep\nadded\nmore"))
        XCTAssertEqual(LineDiff.counts(ops).added, 3)
        XCTAssertEqual(LineDiff.counts(ops).removed, 2)
        XCTAssertEqual(LineDiff.changeCount(ops), 2)
        // Unified: removed lines of a change come before the added ones.
        XCTAssertEqual(LineDiff.unified(ops).map(\.kind), [.same, .same, .del, .add, .same, .del, .add, .add])
        // Aligned: a removed and an added line share a row as a changed line; the rest leave gaps.
        let aligned = LineDiff.aligned(ops)
        XCTAssertEqual(aligned.map(\.kind), [.same, .same, .change, .same, .change, .add])
        XCTAssertEqual(aligned[5], LineDiff.Row(kind: .add, old: nil, new: 5))
    }

    func testVeryDifferentTextsFallBackToReplacing() {
        let old = (0..<6000).map { "old \($0)" }.joined(separator: "\n")
        let new = (0..<6000).map { "new \($0)" }.joined(separator: "\n")
        let ops = LineDiff.ops(lines(old), lines(new))
        XCTAssertEqual(LineDiff.counts(ops).added, 6000)
        XCTAssertEqual(LineDiff.counts(ops).removed, 6000)
    }
}

final class GitHistoryTests: XCTestCase {
    func testParseLogFollowsRenames() {
        let out = "\u{1e}c3\u{1f}c3s\u{1f}1700000300\u{1f}Edit after move\n\n2\t1\tdocs/new.md\n"
            + "\u{1e}c2\u{1f}c2s\u{1f}1700000200\u{1f}Move\n\n0\t0\t{old.md => docs/new.md}\n"
            + "\u{1e}c1\u{1f}c1s\u{1f}1700000100\u{1f}First\n\n5\t0\told.md\n"
        let commits = GitHistory.parseLog(out, path: "docs/new.md")
        XCTAssertEqual(commits.map(\.short), ["c3s", "c2s", "c1s"])
        XCTAssertEqual(commits.map(\.path), ["docs/new.md", "docs/new.md", "old.md"])
        XCTAssertEqual(commits[0].added, 2)
        XCTAssertEqual(commits[0].subject, "Edit after move")
        XCTAssertEqual(GitHistory.renamedPath("a.md => b.md"), "b.md")
        XCTAssertEqual(GitHistory.renamedPath("docs/{a.md => b.md}"), "docs/b.md")
        XCTAssertEqual(GitHistory.renamedPath("{ => sub}/a.md"), "sub/a.md")
    }

    /// A file outside any repository, as AppKit hands it over (bridged from NSURL), whose parent walk once never
    /// reached "/" and grew without bound.
    func testRepositoryLookupStopsAtTheRoot() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("NoRepo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = NSURL(fileURLWithPath: dir.appendingPathComponent("a.md").path) as URL
        XCTAssertNil(GitHistory.repository(for: file))
    }
}

final class SnapshotTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func record(_ path: String, _ age: TimeInterval, size: Int = 10) -> LocalSnapshots.Record {
        LocalSnapshots.Record(path: path, hash: "\(path)-\(age)", taken: now.addingTimeInterval(-age), size: size, added: 0, removed: 0)
    }

    func testRetention() {
        // 60 versions of one file: past 50 they go, and so does anything older than 30 days.
        let many = (0..<60).map { record("a", Double($0) * 60) }
        let old = [record("b", 0), record("b", 40 * 86400), record("c", 90 * 86400)]
        let expired = LocalSnapshots.expired(many + old, now: now)
        XCTAssertEqual(Set(expired.map(\.hash)), Set(many[50...].map(\.hash) + ["b-\(40.0 * 86400)"]),
                       "the newest of a file stays however old it is")

        // Over the size limit the oldest go first, but never a file's newest.
        let big = [record("x", 0, size: 400), record("x", 100, size: 400), record("y", 200, size: 400), record("x", 300, size: 400)]
        let trimmed = LocalSnapshots.expired(big, now: now, maxBytes: 900)
        XCTAssertEqual(trimmed.map(\.hash), ["x-300.0", "x-100.0"])
    }

    @MainActor
    func testSnapshotsKeepEachNewVersion() async throws {
        let folder = TempFolder()
        let data = folder.url.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        let snapshots = LocalSnapshots(store: Store(url: data.appendingPathComponent("db.sqlite")),
                                       folder: data.appendingPathComponent("Snapshots"))
        let file = folder.write("notes.md", "a\nb")
        await snapshots.record(file, text: "a\nb", now: now)
        await snapshots.record(file, text: "a\nb", now: now.addingTimeInterval(120)) // unchanged: nothing new
        await snapshots.record(file, text: "a\nB\nc", now: now.addingTimeInterval(240))
        var list = snapshots.list(file.standardizedFileURL.path)
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list[0].added, 2)
        XCTAssertEqual(list[0].removed, 1)
        XCTAssertEqual(snapshots.content(hash: list[1].hash), "a\nb")

        // A change soon after the last one replaces it instead of adding another.
        await snapshots.record(file, text: "a\nB\nc\nd", now: now.addingTimeInterval(260))
        list = snapshots.list(file.standardizedFileURL.path)
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list[0].added, 3, "counted from the version before the one it replaced")
    }

    @MainActor
    func testVersionRows() {
        let records = [
            LocalSnapshots.Record(path: "p", hash: "h2", taken: now.addingTimeInterval(-60), size: 1, added: 6, removed: 2),
            LocalSnapshots.Record(path: "p", hash: "h1", taken: now.addingTimeInterval(-7200), size: 1, added: 0, removed: 0)
        ]
        let versions = Timeline.snapshotVersions(records, currentHash: "h2", now: now)
        XCTAssertEqual(versions.map(\.title), ["当前", "本地快照"])
        XCTAssertTrue(versions[0].isCurrent)
        XCTAssertTrue(versions[0].time.hasSuffix("+6 −2"))

        let commit = GitHistory.Commit(hash: "abc", short: "abc", date: now.addingTimeInterval(-7200), subject: "Edit",
                                       path: "a.md", added: 1, removed: 0)
        let dirty = Timeline.gitVersions([commit], dirty: true, modified: now, now: now)
        XCTAssertEqual(dirty.map(\.title), ["未提交的修改", "Edit"])
        XCTAssertEqual(dirty[1].time, "2 小时前")
        let clean = Timeline.gitVersions([commit], dirty: false, modified: now, now: now)
        XCTAssertTrue(clean[0].isCurrent)
    }
}

/// The timeline on a file with git history, through a real window.
@MainActor
final class TimelineEndToEndTests: XCTestCase {
    let folder = TempFolder()
    private var controllers: [ReaderWindowController] = []
    private var layout: SavedInspectorLayout?

    override func setUp() async throws {
        layout = SavedInspectorLayout()
    }

    override func tearDown() async throws {
        for c in controllers { c.close() }
        controllers = []
        WelcomeWindowController.close()
        layout?.restore()
    }

    private func git(_ args: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", folder.url.path, "-c", "user.name=Folio", "-c", "user.email=folio@example.com",
                             "-c", "commit.gpgsign=false"] + args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, args.joined(separator: " "))
    }

    func testTimelineShowsGitVersionsAsDiff() async throws {
        try git("init", "-q")
        let url = folder.write("PLAN.md", "# Plan\n\nfirst draft\n")
        try git("add", "PLAN.md")
        try git("commit", "-q", "-m", "First")
        folder.write("PLAN.md", "# Plan\n\nsecond draft\nwith more\n")
        try git("commit", "-q", "-am", "Second")
        folder.write("PLAN.md", "# Plan\n\nsecond draft\nwith more\nand an uncommitted line\n")

        let controller = ReaderWindowController(model: ReaderModel(url: url))
        controller.showWindow(nil)
        controllers.append(controller)
        let model = controller.model
        await waitUntil("rendered") {
            guard model.content == .text else { return false }
            return (await model.web.evaluate("document.querySelector('.md') !== null") as? Bool) == true
        }

        model.toggleTimeline()
        XCTAssertTrue(model.isShowing(.timeline))
        let timeline = try XCTUnwrap(model.focused.timeline)
        await waitUntil("history loaded", timeout: 8) { timeline.versions.count == 3 }
        XCTAssertEqual(timeline.source, .git)
        XCTAssertEqual(timeline.versions.map(\.title), ["未提交的修改", "Second", "First"])
        XCTAssertNil(timeline.selectedID, "the document stays until a version is picked")
        XCTAssertFalse(model.focused.showsDiff)

        timeline.select(timeline.versions[1])
        await waitUntil("diff shown") { (await model.web.evaluate("document.querySelectorAll('.diff.unified .add').length === 1") as? Bool) == true }
        XCTAssertEqual(timeline.added, 1)
        XCTAssertEqual(timeline.removed, 0)

        timeline.select(timeline.versions[2])
        timeline.layout = .split
        await waitUntil("side by side against the first commit") {
            (await model.web.evaluate("document.querySelectorAll('.diff.split .chg').length === 1") as? Bool) == true
        }
        XCTAssertEqual(timeline.added, 3)
        XCTAssertEqual(timeline.removed, 1)

        // The current version puts the document back; the history stays in the card.
        timeline.select(timeline.versions[0])
        XCTAssertFalse(model.focused.showsDiff)
        await waitUntil("document back") { (await model.web.evaluate("document.querySelector('.md') !== null") as? Bool) == true }

        // Folding the card while a diff shows does too.
        timeline.select(timeline.versions[1])
        await waitUntil("diff again") { (await model.web.evaluate("document.querySelector('.diff') !== null") as? Bool) == true }
        model.toggleTimeline()
        XCTAssertNil(model.focused.timeline)
        await waitUntil("document back after folding") { (await model.web.evaluate("document.querySelector('.md') !== null") as? Bool) == true }
        UserDefaults.standard.removeObject(forKey: Timeline.layoutKey)
    }
}
