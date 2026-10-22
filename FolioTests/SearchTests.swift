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
        folder.write("other.txt", "no match")
        let groups = FolderSearch.search("监听", in: [a, b, folder.url.appendingPathComponent("other.txt")])
        XCTAssertEqual(groups.map(\.url.lastPathComponent), ["README.md", "Reader.swift"])
        XCTAssertEqual(groups[0].hits.map(\.line), [2, 3])
        // Markdown heading marks are stripped, code is trimmed.
        XCTAssertEqual(groups[0].hits[0].before + groups[0].hits[0].match, "文件监听")
        XCTAssertEqual(groups[1].hits[0].before, "// ")

        let upper = FolderSearch.search("DISPATCHSOURCE", in: [a])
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
    }
}

/// Search features in a real window.
@MainActor
final class SearchEndToEndTests: XCTestCase {
    let folder = TempFolder()
    private var controllers: [ReaderWindowController] = []

    override func tearDown() async throws {
        for c in controllers { c.close() }
        controllers = []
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
        let url = folder.write("doc.md", "# Doc\n\n## 文件监听\n\n监听文件描述符。\n\n\(filler)\n\n## 末尾\n\n最后再监听一次。\n\n```swift\n// 监听\n```")
        let model = openWindow(url)
        await waitJS(model, "document.querySelector('.md') !== null")

        model.search.open()
        model.search.query = "监听"
        await waitUntil("matches") { model.search.count == 4 }
        XCTAssertEqual(model.search.items.map(\.section), ["文件监听", "文件监听", "末尾", "末尾"])
        XCTAssertEqual(model.search.items[1].match, "监听")

        model.search.pick(2)
        await waitJS(model, "document.getElementById('flash') !== null && document.querySelectorAll('#flash .wave').length === 1")
        await waitJS(model, "window.scrollY > 500")
        XCTAssertFalse(model.search.showResults)

        // ⌘G wraps around to the first match.
        model.search.step(1)
        model.search.step(1)
        XCTAssertEqual(model.search.selection, 0)

        // The file changes on disk: the count follows.
        folder.replaceAtomically("doc.md", "# Doc\n\n监听 only once")
        await waitUntil("refreshed count") { model.search.count == 1 }

        model.search.escape()
        XCTAssertEqual(model.search.query, "")
        model.search.escape()
        XCTAssertFalse(model.search.isOpen)
    }

    func testSearchInLog() async {
        let url = folder.write("app.log", (0..<50).map { "10:00:\(String(format: "%02d", $0)) INFO line \($0)" }.joined(separator: "\n") + "\n10:01:00 ERROR boom\n")
        let model = openWindow(url)
        await waitJS(model, "document.querySelectorAll('.lines.log .ln').length === 51")
        model.search.open()
        model.search.query = "line 1"
        await waitUntil("log matches") { model.search.count == 11 } // line 1, 10–19
        XCTAssertEqual(model.search.items.first?.section, "第 2 行")
        model.search.pick(0)
        await waitJS(model, "document.getElementById('flash') !== null")
    }

    func testSearchPhraseWithInlineCode() async {
        let url = folder.write("readme.md", "- CLI: a `folio` shell script inside the app bundle\n")
        let model = openWindow(url)
        await waitJS(model, "document.querySelector('.md code') !== null")
        model.search.open()
        model.search.query = "CLI: a folio shell script"
        await waitUntil("phrase across inline code") { model.search.count == 1 }
        model.search.pick(0)
        await waitJS(model, "document.getElementById('flash') !== null")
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

    func testQuickOpenJumpsToHeadingInAnotherFile() async {
        folder.write("index.md", "# Index\n\ntext")
        let other = folder.write("guide.md", "# Guide\n\n" + (1...60).map { "para \($0)" }.joined(separator: "\n\n") + "\n\n## 深处标题\n\n" + (1...40).map { "after \($0)" }.joined(separator: "\n\n"))
        folder.setModified("guide.md", Date().addingTimeInterval(-600))
        let model = openWindow(folder.url.appendingPathComponent("index.md"))
        await waitJS(model, "document.querySelector('.md') !== null")

        model.showQuickOpen()
        let quick = model.quickOpen!
        await waitUntil("headings indexed") { quick.headings[other] != nil }
        quick.query = "gui#深处"
        let row = quick.results.headings.first
        XCTAssertEqual(row?.title, "深处标题")
        model.pickQuickOpen(row!)
        XCTAssertNil(model.quickOpen)

        await waitUntil("opened") { model.fileURL == other }
        await waitJS(model, "Math.abs(document.querySelector('h2').getBoundingClientRect().top - 16) < 4")
    }
}
