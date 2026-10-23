import XCTest
@testable import Folio

@MainActor
final class FuzzyAndHeadingTests: XCTestCase {
    func testFuzzy() {
        XCTAssertEqual(Fuzzy.match("README.md", "rea"), [0, 1, 2])
        XCTAssertEqual(Fuzzy.match("README.md", "rmd"), [0, 4, 8])
        XCTAssertNil(Fuzzy.match("README.md", "xyz"))
        XCTAssertEqual(Fuzzy.match("安装说明", "安说"), [0, 2])
        XCTAssertEqual(Fuzzy.match("anything", ""), [])
        // Tight, early matches rank first.
        XCTAssertLessThan(Fuzzy.score(Fuzzy.match("README.md", "rea")!), Fuzzy.score(Fuzzy.match("release-notes.md", "rea")!))
    }

    func testHeadings() {
        let source = """
        ---
        title: # not a heading
        ---
        # Title
        Intro
        ## 安装 ##
        ```
        # inside code
        ```
        Setext Two
        ----------
        > ### Quoted **bold** [link](x.md)
        #NoSpace is text
        """
        let h = HeadingIndex.headings(in: source)
        XCTAssertEqual(h.map(\.text), ["Title", "安装", "Setext Two", "Quoted bold link"])
        XCTAssertEqual(h.map(\.level), [1, 2, 2, 3])
        XCTAssertEqual(h.map(\.index), [0, 1, 2, 3])
    }
}

@MainActor
final class FolderAndQuickOpenSearchTests: XCTestCase {
    let folder = TempFolder()

    func testFolderSearch() {
        let a = folder.write("README.md", "# Folio\n\n## 文件监听\n通过 DispatchSource 监听文件描述符。\nnothing here")
        let b = folder.write("Reader.swift", "import AppKit\n    // 监听文件变化\nfinal class Reader {}")
        let other = folder.write("other.txt", "no match")
        let files = [a, b, other].map { IndexedFile(url: $0, relativePath: $0.lastPathComponent, modified: .now) }
        let groups = FolderSearch.search("监听", in: files)
        XCTAssertEqual(groups.map(\.path), ["README.md", "Reader.swift"])
        XCTAssertEqual(groups[0].hits.map(\.line), [2, 3])
        // Markdown heading marks are stripped, code is trimmed.
        XCTAssertEqual(groups[0].hits[0].before + groups[0].hits[0].match, "文件监听")
        XCTAssertEqual(groups[1].hits[0].before, "// ")

        let upper = FolderSearch.search("DISPATCHSOURCE", in: Array(files.prefix(1)))
        XCTAssertEqual(upper.first?.hits.first?.match, "DispatchSource")
    }

    func testQuickOpenResults() async {
        let old = Date().addingTimeInterval(-600)
        folder.write("README.md", "# Folio\n## 安装\n## 文件监听")
        folder.write("PLAN.md", "## 第一阶段\n## 安装包签名"); folder.setModified("PLAN.md", old)
        folder.write("config.json", "{}"); folder.setModified("config.json", old.addingTimeInterval(-10))
        let model = FolderModel(url: folder.url)
        let quick = QuickOpen(folder: model)
        await waitUntil("headings indexed") { quick.headings.count == 2 }

        // Empty query: files, newest first.
        XCTAssertEqual(quick.results.files.map(\.title), ["README.md", "PLAN.md", "config.json"])
        XCTAssertTrue(quick.results.headings.isEmpty)

        quick.query = "安装"
        XCTAssertEqual(Set(quick.results.headings.map(\.title)), ["安装", "安装包签名"])
        XCTAssertEqual(quick.results.headings.first?.title, "安装")

        quick.query = "rea#安"
        let r = quick.results
        XCTAssertTrue(r.scoped)
        XCTAssertTrue(r.files.isEmpty)
        XCTAssertEqual(r.headings.map(\.title), ["安装"])
        XCTAssertEqual(r.headings.first?.headingIndex, 1)
        XCTAssertEqual(r.headings.first?.subtitle, "README.md · 二级标题")

        // Picking a file to compare with: files only.
        let compare = QuickOpen(folder: model, purpose: .compare)
        await waitUntil("headings indexed") { compare.headings.count == 2 }
        compare.query = "安装"
        XCTAssertTrue(compare.results.headings.isEmpty)
        compare.query = "rea#安"
        XCTAssertEqual(compare.results.files.map(\.title), [], "no file is named like that")
        XCTAssertFalse(compare.results.scoped)
    }
}

@MainActor
final class FileIndexTests: XCTestCase {
    let folder = TempFolder()

    private func mkdir(_ path: String) {
        try! FileManager.default.createDirectory(at: folder.url.appendingPathComponent(path), withIntermediateDirectories: true)
    }

    func testWalkSkipsHiddenAndDependencyFolders() {
        let old = Date().addingTimeInterval(-600)
        for dir in ["docs/deep", ".git-like", "node_modules/pkg", "App.app/Contents"] { mkdir(dir) }
        folder.write("README.md", "x"); folder.setModified("README.md", old)
        folder.write("docs/guide.md", "x")
        folder.write("docs/deep/notes.txt", "x"); folder.setModified("docs/deep/notes.txt", old.addingTimeInterval(-60))
        folder.write("docs/photo.png", data: Data([0x89, 0x50]))
        folder.write(".git-like/config.md", "x")
        folder.write("node_modules/pkg/readme.md", "x")
        folder.write("App.app/Contents/Info.plist", "x")

        let files = FileIndex.files(in: folder.url)
        // Newest first, paths from the folder.
        XCTAssertEqual(files.map(\.relativePath), ["docs/guide.md", "README.md", "docs/deep/notes.txt"])
        XCTAssertEqual(files.first?.url, folder.url.appendingPathComponent("docs/guide.md").standardizedFileURL)
        XCTAssertEqual(FileIndex.files(in: folder.url, limit: 1).count, 1)
    }

    func testGitRepositoryFollowsGitignore() throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: "/usr/bin/git"))
        let git = Process()
        git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        git.arguments = ["init", "-q", folder.url.path]
        try git.run()
        git.waitUntilExit()
        try XCTSkipIf(git.terminationStatus != 0, "git is not set up")

        mkdir("out"); mkdir("src")
        folder.write(".gitignore", "out/\n")
        folder.write("out/report.log", "x")
        folder.write("src/main.swift", "x")
        folder.write("notes.md", "x")
        XCTAssertEqual(Set(FileIndex.files(in: folder.url).map(\.relativePath)), ["src/main.swift", "notes.md"])
        // A subfolder of the repository lists its own files only.
        XCTAssertEqual(FileIndex.files(in: folder.url.appendingPathComponent("src")).map(\.relativePath), ["main.swift"])
    }
}

/// Search features in a real window.
@MainActor
final class SearchEndToEndTests: XCTestCase {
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

    private func openWindow(_ url: URL) -> ReaderModel {
        let controller = ReaderWindowController(model: ReaderModel(url: url))
        controller.showWindow(nil)
        controllers.append(controller)
        return controller.model
    }

    private func js(_ model: ReaderModel, _ expr: String) async -> Any? { await model.web.evaluate(expr) }

    private func waitJS(_ model: ReaderModel, _ check: String, file: StaticString = #filePath, line: UInt = #line) async {
        await waitUntil(check, timeout: 8, {
            model.content == .text ? (await self.js(model, check) as? Bool) == true : false
        }, file: file, line: line)
    }

    func testInDocumentSearchPickAndRefresh() async {
        let filler = (1...80).map { "Filler paragraph \($0)." }.joined(separator: "\n\n")
        let url = folder.write("doc.md", "# Doc\n\n## 文件监听\n\n监听文件描述符。\n\n\(filler)\n\n## 末尾\n\n最后再`监`听一次。\n\n```swift\n// 监听\n```")
        let model = openWindow(url)
        await waitJS(model, "document.querySelector('.md') !== null")

        // ⌘F shows the right column's search card.
        model.find()
        XCTAssertTrue(model.isShowing(.search))
        XCTAssertTrue(model.search.isOpen)
        model.search.query = "监听"
        await waitUntil("matches") { model.search.count == 4 }
        XCTAssertEqual(model.search.items.map(\.section), ["文件监听", "文件监听", "末尾", "末尾"])
        XCTAssertEqual(model.search.items[1].match, "监听")

        // The third match spans inline code; picking it still marks it.
        model.search.pick(2)
        await waitJS(model, "document.getElementById('flash') !== null && document.querySelectorAll('#flash .wave').length > 0")
        await waitJS(model, "window.scrollY > 500")

        // ⌘G wraps around to the first match.
        model.search.step(1)
        model.search.step(1)
        XCTAssertEqual(model.search.selection, 0)

        // The file changes on disk: the count follows.
        folder.replaceAtomically("doc.md", "# Doc\n\n监听 only once")
        await waitUntil("refreshed count") { model.search.count == 1 }

        XCTAssertTrue(model.search.escape())
        XCTAssertEqual(model.search.query, "")
        XCTAssertFalse(model.search.escape(), "an empty field hands the keyboard back instead")

        // Hiding the column stops the marking; the card keeps its place.
        model.toggleInspector()
        XCTAssertFalse(model.search.isOpen)
    }

    func testFolderSearchOpensAndMarksHit() async {
        let old = Date().addingTimeInterval(-600)
        folder.write("a.md", "# A\n\nnothing")
        let target = folder.write("b.md", "# B\n\n" + (1...60).map { "para \($0)" }.joined(separator: "\n\n") + "\n\n深处的关键词在这里")
        folder.setModified("b.md", old)
        let model = openWindow(folder.url.appendingPathComponent("a.md"))
        await waitJS(model, "document.querySelector('.md') !== null")

        model.toggleFolderSearch()
        XCTAssertNotNil(model.folderSearch)
        model.folderSearch?.query = "关键词"
        await waitUntil("folder results") { model.folderSearch?.total == 1 }
        let group = model.folderSearch!.groups[0]
        XCTAssertEqual(group.url, target)
        model.pickFolderHit(group.url, group.hits[0])

        await waitUntil("opened") { model.fileURL == target }
        await waitJS(model, "document.getElementById('flash') !== null && window.scrollY > 300")
        XCTAssertEqual(model.folderSearch?.current?.line, group.hits[0].line)

        model.closeFolderSearch()
        XCTAssertNil(model.folderSearch)
    }

    func testQuickOpenJumpsToHeadingInAnotherFile() async throws {
        folder.write("index.md", "# Index\n\ntext")
        try? FileManager.default.createDirectory(at: folder.url.appendingPathComponent("docs"), withIntermediateDirectories: true)
        let other = folder.write("docs/guide.md", "# Guide\n\n" + (1...60).map { "para \($0)" }.joined(separator: "\n\n") + "\n\n## 深处标题\n\n" + (1...40).map { "after \($0)" }.joined(separator: "\n\n"))
        folder.setModified("docs/guide.md", Date().addingTimeInterval(-600))
        let model = openWindow(folder.url.appendingPathComponent("index.md"))
        await waitJS(model, "document.querySelector('.md') !== null")

        model.showQuickOpen()
        let quick = model.quickOpen!
        await waitUntil("headings indexed") { quick.headings[other] != nil }
        quick.query = "gui#深处"
        let row = quick.results.headings.first
        XCTAssertEqual(row?.title, "深处标题")
        XCTAssertEqual(row?.subtitle, "docs/guide.md · 二级标题")
        model.pickQuickOpen(row!)
        XCTAssertNil(model.quickOpen)

        await waitUntil("opened") { model.fileURL == other }
        // The file is in a subfolder: the sidebar shows that folder, ⌘P still searches the one the window opened on.
        XCTAssertEqual(model.folder?.url, other.deletingLastPathComponent())
        XCTAssertEqual(model.root, folder.url.standardizedFileURL)
        await waitJS(model, "Math.abs(document.querySelector('h2').getBoundingClientRect().top - 16) < 4")

        // ⌥↩ opens the pick in a new pane beside the current one.
        model.showQuickOpen()
        let again = try XCTUnwrap(model.quickOpen)
        again.query = "index"
        await waitUntil("indexed") { !again.results.files.isEmpty }
        model.pickQuickOpen(try XCTUnwrap(again.results.files.first), newPane: true)
        XCTAssertEqual(model.panes.map { $0.fileURL?.lastPathComponent }, ["guide.md", "index.md"])
        XCTAssertEqual(model.focusedIndex, 1)
    }
}
