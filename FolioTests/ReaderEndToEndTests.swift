import XCTest
@testable import Folio

/// Drives a real reading window: file on disk -> loader -> watcher -> web renderer, and checks the page's DOM.
@MainActor
final class ReaderEndToEndTests: XCTestCase {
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

    private func waitRendered(_ model: ReaderModel, _ check: String, timeout: TimeInterval = 8,
                              file: StaticString = #filePath, line: UInt = #line) async {
        await waitUntil(check, timeout: timeout, {
            model.content == .text ? (await self.js(model, check) as? Bool) == true : false
        }, file: file, line: line)
    }

    // MARK: Markdown

    func testMarkdownRendering() async {
        let url = folder.write("README.md", """
        ---
        title: hidden
        ---
        # Folio

        Intro with $e^{i\\pi}$ math.

        ## 安装

        - [x] done
        - [ ] todo

        ## 文件监听

        ```swift
        let a = 1
        ```

        | a | b |
        |---|---|
        | 1 | 2 |

        <script>window.bad = 1</script>
        <img src="nope.png" onerror="window.bad = 2">
        """)
        let model = openWindow(url)
        await waitRendered(model, "document.querySelector('.md') !== null")

        await waitUntil("outline") { model.outline.count == 2 }
        // A single H1 is the title, so the outline starts at H2.
        XCTAssertEqual(model.outline.map(\.text), ["安装", "文件监听"])

        let checks: [String: String] = [
            "front matter hidden": "!document.body.innerText.includes('title: hidden')",
            "code block highlighted": "document.querySelectorAll('.codeblock .hljs-keyword').length === 1",
            "table wrapped": "document.querySelectorAll('.table-wrap table').length === 1",
            "task list": "document.querySelectorAll('.task-list-item input[type=checkbox]').length === 2",
            "math": "document.querySelectorAll('.katex').length > 0",
            "no script": "document.querySelectorAll('#root script').length === 0",
            "no handlers": "document.querySelector('#root img').getAttribute('onerror') === null",
            "nothing ran": "window.bad === undefined"
        ]
        for (name, expr) in checks {
            let ok = await js(model, expr) as? Bool
            XCTAssertEqual(ok, true, name)
        }
    }

    func testOutlineClickScrollsToHeading() async {
        let filler = (1...40).map { "Paragraph \($0) " + String(repeating: "text ", count: 30) }.joined(separator: "\n\n")
        let url = folder.write("doc.md", "# Doc\n\n## One\n\n\(filler)\n\n## Two\n\n\(filler)\n\n## Three\n\n\(filler)")
        let model = openWindow(url)
        await waitUntil("outline") { model.outline.count == 3 }
        let target = model.outline[2].id

        model.scrollTo(heading: target)
        await waitRendered(model, "Math.abs(document.getElementById('\(target)').getBoundingClientRect().top - 16) < 2")
        // Once the page settles the outline still marks the heading that was clicked.
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(model.currentHeading, target)
    }

    func testReloadKeepsScrollPositionAndShowsNotice() async {
        let paragraphs = (1...200).map { "Paragraph \($0) " + String(repeating: "text ", count: 30) }
        let url = folder.write("long.md", "# Long\n\n" + paragraphs.joined(separator: "\n\n"))
        let model = openWindow(url)
        await waitRendered(model, "document.querySelectorAll('.md p').length === 200")

        _ = await js(model, "(window.scrollTo(0, 4000), window.scrollY)")
        let before = await js(model, "window.scrollY") as? Double ?? 0
        XCTAssertGreaterThan(before, 3000)
        let topLine = await js(model, "document.elementFromPoint(100, 40).closest('[data-line]').dataset.line") as? String

        // An agent appends a paragraph at the end, saving atomically.
        folder.replaceAtomically("long.md", "# Long\n\n" + (paragraphs + ["Added at the end"]).joined(separator: "\n\n"))
        await waitUntil("updated notice") { model.notice == .updated }
        await waitRendered(model, "document.querySelectorAll('.md p').length === 201")

        let after = await js(model, "window.scrollY") as? Double ?? 0
        XCTAssertEqual(after, before, accuracy: 2)
        let topLineAfter = await js(model, "document.elementFromPoint(100, 40).closest('[data-line]').dataset.line") as? String
        XCTAssertEqual(topLine, topLineAfter)
    }

    func testCopySelectionAsMarkdown() async {
        let url = folder.write("sel.md", "First **bold** para.\n\nSecond para.\n\nThird.")
        let model = openWindow(url)
        await waitRendered(model, "document.querySelectorAll('.md p').length === 3")
        _ = await js(model, """
        (() => { const ps = document.querySelectorAll('.md p'); const r = document.createRange();
          r.setStart(ps[0].firstChild, 0); r.setEnd(ps[1].firstChild, 6);
          const s = getSelection(); s.removeAllRanges(); s.addRange(r); return true })()
        """)
        let markdown = await js(model, "Folio.selectionMarkdown()") as? String
        XCTAssertEqual(markdown, "First **bold** para.\n\nSecond para.")
    }

    func testSourceViewToggle() async {
        let url = folder.write("s.md", "# T\n\n## A\n\ntext")
        let model = openWindow(url)
        await waitRendered(model, "document.querySelector('.md') !== null")
        model.toggleSource()
        await waitRendered(model, "document.querySelectorAll('.lines.code .ln').length === 5")
        model.toggleSource()
        await waitRendered(model, "document.querySelector('.md') !== null")
    }

    // MARK: Other kinds

    func testCodeView() async {
        let url = folder.write("config.json", "{\n  \"name\": \"Folio\",\n  \"n\": 1\n}\n")
        let model = openWindow(url)
        await waitRendered(model, "document.querySelectorAll('.lines.code .ln').length === 4")
        XCTAssertTrue(model.subtitle.hasSuffix("· JSON"))
        let gutter = await js(model, "document.querySelector('.ln .g').textContent") as? String
        XCTAssertEqual(gutter, "1")
        let colored = await js(model, "document.querySelectorAll('.hljs-attr').length") as? Int
        XCTAssertEqual(colored, 2)
    }

    func testLogFollowsAppends() async {
        let url = folder.write("build.log", "10:00:00 INFO start\n10:00:01 WARN careful\n10:00:02 ERROR broke\n")
        let model = openWindow(url)
        await waitRendered(model, "document.querySelectorAll('.lines.log .ln').length === 3")
        let levels = await js(model, "[...document.querySelectorAll('.lv')].map(e => e.className).join('|')") as? String
        XCTAssertEqual(levels, "lv|lv lv-warn|lv lv-error")

        folder.append("build.log", "10:00:03 INFO more\n10:00:04 INFO done\n")
        await waitRendered(model, "document.querySelectorAll('.lines.log .ln').length === 5")
        let fresh = await js(model, "document.querySelectorAll('.ln.fresh').length") as? Int
        XCTAssertEqual(fresh, 2)
        let pill = await js(model, "!document.getElementById('follow').hidden") as? Bool
        XCTAssertEqual(pill, true)
    }

    func testPlainTextInGB18030() async {
        let url = folder.write("读书笔记.txt", "第一行\n\n第三行", encoding: TextLoader.gb18030)
        let model = openWindow(url)
        await waitRendered(model, "document.querySelectorAll('.plain .pl').length === 3")
        XCTAssertTrue(model.subtitle.hasSuffix("· GB18030"))
    }

    // MARK: File states

    func testEmptyThenFilled() async {
        let url = folder.write("notes.md", "")
        let model = openWindow(url)
        await waitUntil("empty state") { model.content == .empty }
        folder.append("notes.md", "## Now\n\nsomething")
        await waitRendered(model, "document.querySelector('.md h2') !== null")
    }

    func testBinaryOpenAsTextAnyway() async {
        let url = folder.write("archive.dat", data: Data([0x50, 0x4B, 0x00, 0x00, 0x41, 0x42]))
        let model = openWindow(url)
        await waitUntil("binary state") { model.content == .binary }
        model.openAsTextAnyway()
        await waitRendered(model, "document.querySelector('.plain') !== null")
    }

    func testDeletedThenRecreated() async {
        let url = folder.write("PLAN.md", "# Plan\n\ntext")
        let model = openWindow(url)
        await waitRendered(model, "document.querySelector('.md') !== null")
        try? FileManager.default.removeItem(at: url)
        await waitUntil("gone", timeout: 4) { model.gone }
        let stale = await js(model, "document.body.classList.contains('stale')") as? Bool
        XCTAssertEqual(stale, true)

        folder.write("PLAN.md", "# Plan\n\nback")
        await waitUntil("back", timeout: 4) { !model.gone }
        await waitRendered(model, "document.body.innerText.includes('back') && !document.body.classList.contains('stale')")
    }

    // MARK: Folders and links

    func testFolderOpensNewestFileAndLinksNavigate() async {
        let old = Date().addingTimeInterval(-600)
        folder.write("other.md", "## Other heading"); folder.setModified("other.md", old)
        folder.write("index.md", "[go](other.md#other-heading)")
        let model = openWindow(folder.url)
        await waitUntil("newest file opened") { model.fileURL?.lastPathComponent == "index.md" }
        XCTAssertEqual(model.folder?.files.map(\.name), ["index.md", "other.md"])
        await waitRendered(model, "document.querySelector('.md a') !== null")

        _ = await js(model, "(document.querySelector('.md a').click(), true)")
        await waitUntil("link opened in the same window") { model.fileURL?.lastPathComponent == "other.md" }
    }
}
