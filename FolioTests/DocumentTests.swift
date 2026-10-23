import XCTest
@testable import Folio

@MainActor
final class TextLoaderTests: XCTestCase {
    let folder = TempFolder()

    func testUTF8() throws {
        let url = folder.write("a.txt", "你好 hello")
        guard case .text(let t) = TextLoader.load(url, forceText: false) else { return XCTFail() }
        XCTAssertEqual(t.text, "你好 hello")
        XCTAssertNil(t.encodingLabel)
    }

    func testUTF8BOMIsDropped() {
        let url = folder.write("a.txt", data: Data([0xEF, 0xBB, 0xBF]) + Data("abc".utf8))
        guard case .text(let t) = TextLoader.load(url, forceText: false) else { return XCTFail() }
        XCTAssertEqual(t.text, "abc")
    }

    func testUTF16WithBOMIsNotBinary() {
        let url = folder.write("a.txt", data: Data([0xFF, 0xFE]) + "日志".data(using: .utf16LittleEndian)!)
        guard case .text(let t) = TextLoader.load(url, forceText: false) else { return XCTFail() }
        XCTAssertEqual(t.text, "日志")
        XCTAssertEqual(t.encodingLabel, "UTF-16")
    }

    func testGB18030() {
        let url = folder.write("读书笔记.txt", "第三章 读后\n真正好用的工具", encoding: TextLoader.gb18030)
        guard case .text(let t) = TextLoader.load(url, forceText: false) else { return XCTFail() }
        XCTAssertEqual(t.text, "第三章 读后\n真正好用的工具")
        XCTAssertEqual(t.encodingLabel, "GB18030")
    }

    func testBinaryAndOpenAnyway() {
        let url = folder.write("archive.dat", data: Data([0x50, 0x4B, 0x03, 0x04, 0x00, 0x00, 0xFF, 0x41]))
        guard case .binary = TextLoader.load(url, forceText: false) else { return XCTFail() }
        guard case .text(let t) = TextLoader.load(url, forceText: true) else { return XCTFail() }
        XCTAssertTrue(t.text.contains("PK"))
    }

    func testAppendedReadsOnlyWhatALogAdded() {
        let url = folder.write("app.log", "one\n")
        guard case .text(let first) = TextLoader.load(url, forceText: false) else { return XCTFail() }
        folder.append("app.log", "two\n")
        let added = TextLoader.appended(to: url, known: first.data.count, tail: first.data, encoding: .utf8)
        XCTAssertEqual(added?.text, "two\n")
        XCTAssertEqual(added?.byteCount, 8)

        // Rewritten rather than grown: the bytes before the new ones differ.
        folder.write("app.log", "ONE\ntwo\nthree\n")
        XCTAssertNil(TextLoader.appended(to: url, known: 8, tail: added!.tail, encoding: .utf8))
        // Not grown at all.
        XCTAssertNil(TextLoader.appended(to: url, known: 14, tail: Data("three\n".utf8), encoding: .utf8))
    }

    func testStartsLikeText() {
        XCTAssertTrue(TextLoader.startsLikeText(folder.write("LICENSE", "MIT License")))
        XCTAssertTrue(TextLoader.startsLikeText(folder.write("NOTES", data: Data([0xFF, 0xFE]) + "笔记".data(using: .utf16LittleEndian)!)))
        XCTAssertFalse(TextLoader.startsLikeText(folder.write("tool", data: Data([0xCF, 0xFA, 0xED, 0xFE, 0x0C, 0x00, 0x00, 0x01]))))
    }

    func testEmptyAndMissing() {
        let url = folder.write("empty.md", "")
        guard case .empty = TextLoader.load(url, forceText: false) else { return XCTFail() }
        guard case .missing = TextLoader.load(folder.url.appendingPathComponent("nope.md"), forceText: false) else { return XCTFail() }
    }
}

@MainActor
final class FileKindTests: XCTestCase {
    private func kind(_ name: String) -> FileKind { FileKind(url: URL(fileURLWithPath: "/tmp/" + name)) }

    func testKinds() {
        XCTAssertEqual(kind("README.md"), .markdown)
        XCTAssertEqual(kind("notes.MARKDOWN"), .markdown)
        XCTAssertEqual(kind("build.log"), .log)
        XCTAssertEqual(kind("app.log.1"), .log)
        XCTAssertEqual(kind("notes.txt"), .text)
        XCTAssertEqual(kind("LICENSE"), .text)
        XCTAssertEqual(kind("config.json"), .code(language: "json", label: "JSON"))
        XCTAssertEqual(kind("Makefile"), .code(language: "makefile", label: "Makefile"))
        XCTAssertEqual(kind("Reader.swift"), .code(language: "swift", label: "Swift"))
    }

    func testOpenable() {
        for name in ["a.md", "a.json", "a.log", "LICENSE", "a.txt", "a.swift", "a.csv"] {
            XCTAssertTrue(FileKind.isOpenable(URL(fileURLWithPath: "/tmp/" + name)), name)
        }
        for name in ["a.png", "a.zip", "a.dat", "a.pdf", "a.mp4"] {
            XCTAssertFalse(FileKind.isOpenable(URL(fileURLWithPath: "/tmp/" + name)), name)
        }
    }
}

@MainActor
final class RelativeTimeTests: XCTestCase {
    func testStrings() {
        let cal = Calendar.current
        let now = cal.date(from: DateComponents(year: 2026, month: 10, day: 22, hour: 18, minute: 0))!
        XCTAssertEqual(RelativeTime.string(for: now.addingTimeInterval(-20), now: now), "刚刚")
        XCTAssertEqual(RelativeTime.string(for: now.addingTimeInterval(-15 * 60), now: now), "15 分钟")
        XCTAssertEqual(RelativeTime.string(for: now.addingTimeInterval(-70 * 60), now: now), "1 小时")
        XCTAssertEqual(RelativeTime.string(for: cal.date(bySettingHour: 9, minute: 40, second: 0, of: now)!, now: now), "9:40")
        XCTAssertEqual(RelativeTime.string(for: now.addingTimeInterval(-86_400), now: now), "昨天")
        XCTAssertEqual(RelativeTime.string(for: cal.date(from: DateComponents(year: 2026, month: 10, day: 20))!, now: now), "周二")
        XCTAssertEqual(RelativeTime.string(for: cal.date(from: DateComponents(year: 2026, month: 10, day: 9))!, now: now), "10月9日")
        XCTAssertEqual(RelativeTime.string(for: cal.date(from: DateComponents(year: 2024, month: 3, day: 2))!, now: now), "2024/3/2")
    }
}

@MainActor
final class WatcherTests: XCTestCase {
    let folder = TempFolder()

    func testWriteAtomicReplaceAndDelete() async {
        folder.write("a.md", "one")
        var events: [FileWatcher.Event] = []
        let watcher = FileWatcher(url: folder.url.appendingPathComponent("a.md")) { events.append($0) }
        XCTAssertTrue(watcher.start())

        folder.append("a.md", " two")
        await waitUntil("write event") { events.contains(.changed) }

        events.removeAll()
        folder.replaceAtomically("a.md", "three")
        await waitUntil("atomic save is seen as a change") { events.contains(.changed) }
        XCTAssertFalse(events.contains(.gone))

        // Still watching the new file after the rename.
        events.removeAll()
        folder.append("a.md", " four")
        await waitUntil("write after atomic save") { events.contains(.changed) }

        events.removeAll()
        try? FileManager.default.removeItem(at: folder.url.appendingPathComponent("a.md"))
        await waitUntil("gone after delete", timeout: 4) { events.contains(.gone) }
    }

    func testFolderListing() async {
        let base = Date().addingTimeInterval(-3600)
        folder.write("old.md", "x"); folder.setModified("old.md", base)
        folder.write("new.json", "{}"); folder.setModified("new.json", base.addingTimeInterval(60))
        folder.write(".hidden.md", "x")
        folder.write("photo.png", data: Data([0x89, 0x50]))
        folder.write("tool", data: Data([0xCF, 0xFA, 0xED, 0xFE, 0x0C, 0x00, 0x00, 0x01])) // an executable
        folder.write("LICENSE", "MIT"); folder.setModified("LICENSE", base.addingTimeInterval(-60))
        try? FileManager.default.createDirectory(at: folder.url.appendingPathComponent("sub.md"), withIntermediateDirectories: true)

        let model = FolderModel(url: folder.url)
        XCTAssertEqual(model.files.map(\.name), ["new.json", "old.md", "LICENSE"])

        var changes = 0
        model.onChange = { changes += 1 }
        folder.write("newest.log", "line\n")
        await waitUntil("FSEvents picks up the new file") { model.files.first?.name == "newest.log" }
        XCTAssertGreaterThan(changes, 0)
    }

    func testOnlyDirectChildrenConcernTheListing() {
        let folder = URL(fileURLWithPath: "/Users/me/Notes")
        XCTAssertTrue(FolderModel.concerns(["/Users/me/Notes/a.md"], folder: folder))
        XCTAssertTrue(FolderModel.concerns(["/users/me/notes/A.md"], folder: folder), "the volume ignores case")
        XCTAssertTrue(FolderModel.concerns(["/Users/me/Notes/"], folder: folder), "the folder itself")
        XCTAssertTrue(FolderModel.concerns(["/Users/me"], folder: folder), "a folder above it moved")
        XCTAssertFalse(FolderModel.concerns(["/Users/me/Notes/node_modules/x/index.js", "/Users/me/Other/a.md"], folder: folder))
    }
}

@MainActor
final class StoreTests: XCTestCase {
    let folder = TempFolder()

    func testRecents() throws {
        let store = Store(url: folder.url.appendingPathComponent("test.sqlite"))
        let sub = folder.url.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let a = folder.write("a.md", "a")
        let b = folder.write("docs/b.md", "b")
        let c = folder.write("c.md", "c")
        Recents.noteOpened(file: a, store: store)
        Recents.noteOpened(file: b, store: store)
        Recents.noteOpened(file: c, store: store)
        Recents.noteOpened(file: a, store: store)
        XCTAssertEqual(Recents.files(store: store).map(\.url.lastPathComponent), ["a.md", "c.md", "b.md"])
        // Each folder remembers the file last read in it.
        let folders = Recents.folders(store: store)
        XCTAssertEqual(folders.map(\.url.lastPathComponent), [folder.url.lastPathComponent, "docs"])
        XCTAssertEqual(folders.first?.lastFile?.lastPathComponent, "a.md")

        // Deleted files drop out of the list.
        try FileManager.default.removeItem(at: c)
        XCTAssertEqual(Recents.files(store: store).map(\.url.lastPathComponent), ["a.md", "b.md"])

        // Visiting an empty folder keeps its last file.
        Recents.noteOpened(folder: folder.url, store: store)
        XCTAssertEqual(Recents.folders(store: store).first?.lastFile?.lastPathComponent, "a.md")
    }

    func testFailedTransactionRollsBack() {
        let store = Store(url: folder.url.appendingPathComponent("test.sqlite"))
        let committed = store.transaction {
            store.execute("INSERT INTO recent_files (path, opened) VALUES (?, ?)", [.text("/a.md"), .double(1)])
            store.execute("INSERT INTO no_such_table (x) VALUES (?)", [.int(1)])
        }
        XCTAssertFalse(committed)
        XCTAssertTrue(store.query("SELECT path FROM recent_files").isEmpty)
        XCTAssertTrue(store.transaction { store.execute("DELETE FROM recent_files") })
    }
}

final class DocumentDateTests: XCTestCase {
    func testFrontMatterBeforeModificationDate() {
        let modified = DateComponents(calendar: .current, year: 2026, month: 3, day: 9, hour: 12).date!
        XCTAssertEqual(DocumentDate.line(text: "---\nupdated: 2026-10-20\n---\n# A", modified: modified), "更新于 2026年10月20日")
        // updated, then lastmod, then date, whatever their order in the block.
        XCTAssertEqual(DocumentDate.line(text: "---\ndate: 2025-01-02\nlastmod: \"2026-02-03T09:30:00Z\"\n---\n", modified: modified),
                       "更新于 2026年2月3日")
        XCTAssertEqual(DocumentDate.line(text: "---\ntitle: x\ndate: 2025/1/2\n...\n", modified: modified), "更新于 2025年1月2日")
        // No front matter, an unparsable date, or a date key outside the block: the file's date.
        XCTAssertEqual(DocumentDate.line(text: "# A\n\nupdated: 2020-01-01", modified: modified), "更新于 2026年3月9日")
        XCTAssertEqual(DocumentDate.line(text: "---\nupdated: soon\n---\n", modified: modified), "更新于 2026年3月9日")
        XCTAssertEqual(DocumentDate.line(text: "---\ntitle: a\n---\nupdated: 2020-01-01", modified: modified), "更新于 2026年3月9日")
        XCTAssertNil(DocumentDate.line(text: "# A", modified: nil))
    }
}
