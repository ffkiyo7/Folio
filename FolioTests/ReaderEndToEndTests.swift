import XCTest
@testable import Folio

/// Drives a real reading window: file on disk -> loader -> watcher -> web renderer, and checks the page's DOM.
@MainActor
final class ReaderEndToEndTests: XCTestCase {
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
            "date line": "document.querySelector('.md > .doc-date').textContent.startsWith('更新于 ')",
            "code block highlighted": "document.querySelectorAll('.codeblock .hljs-keyword').length === 1",
            "table wrapped": "document.querySelectorAll('.table-wrap table').length === 1",
            "task list": "document.querySelectorAll('.task-list-item input[type=checkbox]').length === 2",
            "math": "document.querySelectorAll('.katex').length > 0",
            "no script": "document.querySelectorAll('#root script').length === 0",
            "no handlers": "document.querySelector('#root img').getAttribute('onerror') === null",
            "nothing ran": "window.bad === undefined",
            // 拷贝全文为富文本: styles inlined, each formula once as TeX, task boxes as characters, no controls.
            "rich copy": """
            (() => { const r = Folio.documentRich(); return r.html.includes('color:#9B2393') && !r.html.includes('class=')
              && r.html.split('$e^{i\\\\pi}$').length === 2 && !r.html.includes('更新于') && !r.html.includes('拷贝代码')
              && r.text.split('e^{i\\\\pi}').length === 2 && r.text.includes('☑ done') && r.text.includes('☐ todo') })()
            """,
            // ⌘C on part of the document: the same, for the selection.
            "rich selection copy": """
            (() => { const r = document.createRange(); r.selectNodeContents(document.querySelector('.codeblock code'));
              const s = getSelection(); s.removeAllRanges(); s.addRange(r); const dt = new DataTransfer();
              document.dispatchEvent(new ClipboardEvent('copy', { clipboardData: dt, bubbles: true, cancelable: true }));
              const h = dt.getData('text/html');
              return h.startsWith('<pre style=') && h.includes('color:#9B2393') && dt.getData('text/plain') === 'let a = 1' })()
            """
        ]
        for (name, expr) in checks {
            let ok = await js(model, expr) as? Bool
            XCTAssertEqual(ok, true, name)
        }

        // Past the sanitizer, the page's CSP still runs no inline script or handler.
        _ = await js(model, """
        (() => {
          const s = document.createElement('script'); s.textContent = 'window.bad = 3'; document.body.appendChild(s);
          const d = document.createElement('div'); d.innerHTML = '<img src="nope.png" onerror="window.bad = 4">';
          document.body.appendChild(d);
          return true;
        })()
        """)
        try? await Task.sleep(for: .milliseconds(400))
        let ran = await js(model, "window.bad === undefined") as? Bool
        XCTAssertEqual(ran, true, "CSP blocks inline scripts")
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

    // MARK: Annotations

    func testAnnotationFollowsItsTextAndIsKeptWhenLost() async {
        let url = folder.write("notes.md", "# Notes\n\nKeep the cold start under half a second.\n\nAnother paragraph.")
        var model = openWindow(url)
        await waitRendered(model, "document.querySelectorAll('.md p').length === 2")
        _ = await js(model, """
        (() => { const t = document.querySelectorAll('.md p')[0].firstChild; const i = t.data.indexOf('half');
          const r = document.createRange(); r.setStart(t, i); r.setEnd(t, i + 'half a second'.length);
          const s = getSelection(); s.removeAllRanges(); s.addRange(r); return true })()
        """)
        model.annotateSelection(withNote: false)
        await waitUntil("annotation placed") { model.focused.placedIDs.count == 1 }
        let highlighted = "(() => { const h = CSS.highlights.get('folio-ann-yellow'); if (!h || h.size !== 1) return null;"
            + " const r = [...h][0]; return r.toString() + '|' + r.startContainer.parentElement.closest('p').textContent })()"
        var placed = await js(model, highlighted) as? String
        XCTAssertEqual(placed, "half a second|Keep the cold start under half a second.")
        var annotation = model.focused.annotations[0]
        annotation.note = "measure first"
        model.focused.update(annotation)

        // The notes panel numbers the highlight.
        model.showNotes()
        await waitRendered(model, "document.querySelectorAll('#ann-layer .ann-no').length === 1")

        // Text added above: the highlight moves with its passage.
        folder.replaceAtomically("notes.md", "# Notes\n\nA new intro.\n\nKeep the cold start under half a second.\n\nAnother paragraph.")
        await waitRendered(model, "document.querySelectorAll('.md p').length === 3")
        placed = await js(model, highlighted) as? String
        XCTAssertEqual(placed, "half a second|Keep the cold start under half a second.")

        // The passage rewritten: the annotation is kept, listed as lost.
        folder.replaceAtomically("notes.md", "# Notes\n\nA new intro.\n\nKeep the cold start fast.\n\nAnother paragraph.")
        await waitUntil("lost") { model.focused.missingIDs == [annotation.id] }
        XCTAssertTrue(model.focused.placedIDs.isEmpty)

        // Reopened, it is still there with its note.
        for c in controllers { c.close() }
        controllers = []
        model = openWindow(url)
        await waitUntil("lost after reopening") { model.focused.missingIDs == [annotation.id] }
        XCTAssertEqual(model.focused.annotations.map(\.note), ["measure first"])
        model.focused.deleteAnnotation(annotation.id)
        XCTAssertTrue(AnnotationStore.list(url.standardizedFileURL.path).isEmpty)
    }

    // MARK: Split view

    func testDropOpensSplitAndClosingPaneKeepsTheOther() async {
        let a = folder.write("a.md", "# A\n\nalpha")
        let b = folder.write("b.md", "# B\n\nbeta")
        let model = openWindow(a)
        await waitRendered(model, "document.body.innerText.includes('alpha')")

        // A file dragged over the right half of the page opens beside it and becomes the current pane.
        let page = model.focused.web.view
        let drag = FakeDrag(b, at: NSPoint(x: page.bounds.width * 0.75, y: page.bounds.midY), in: page)
        XCTAssertEqual(page.draggingEntered(drag), .generic, "taken without the system's + badge")
        XCTAssertEqual(model.dropZone, .insert(1))
        XCTAssertTrue(page.performDragOperation(drag))
        XCTAssertFalse(model.isDropTargeted)
        XCTAssertEqual(model.panes.map { $0.fileURL?.lastPathComponent }, ["a.md", "b.md"])
        XCTAssertEqual(model.fileURL?.lastPathComponent, "b.md")
        await waitRendered(model, "document.body.innerText.includes('beta')")
        let left = await model.panes[0].web.evaluate("document.body.innerText.includes('alpha')") as? Bool
        XCTAssertEqual(left, true)
        XCTAssertEqual(model.otherOpenFiles, [a.standardizedFileURL])

        // A file that is already open focuses its pane instead of opening twice.
        model.handleDrop([a], zone: .replace(1))
        XCTAssertEqual(model.panes.count, 2)
        XCTAssertEqual(model.focusedIndex, 0)

        // ⌘W closes the current pane while there are two; the window stays.
        model.closeFocusedPaneOrWindow()
        XCTAssertEqual(model.panes.map { $0.fileURL?.lastPathComponent }, ["b.md"])
        XCTAssertEqual(model.title, "b.md")
        XCTAssertTrue(model.window?.isVisible == true)
    }

    func testCompareMarksDifferencesAndScrollsTogether() async {
        let shared = (1...80).map { "Line \($0)" }
        let a = folder.write("old.md", (["# Plan", "removed line"] + shared).joined(separator: "\n"))
        let b = folder.write("new.md", (["# Plan"] + shared + ["added line"]).joined(separator: "\n"))
        let model = openWindow(a)
        await waitRendered(model, "document.querySelector('.md') !== null")

        model.compare(with: b)
        XCTAssertEqual(model.panes.map { $0.fileURL?.lastPathComponent }, ["old.md", "new.md"])
        XCTAssertTrue(model.markDifferences)
        let left = model.panes[0], right = model.panes[1]
        await waitUntil("both sides marked") {
            let marked = await left.web.evaluate("document.querySelectorAll('.diff.left .del').length === 1") as? Bool
            let added = await right.web.evaluate("document.querySelectorAll('.diff.right .add').length === 1") as? Bool
            return marked == true && added == true
        }
        XCTAssertEqual(model.differenceCount, 2)
        // Rows line up: the line missing on one side leaves a gap there.
        let gaps = await right.web.evaluate("document.querySelectorAll('.diff.right .gap').length") as? Int
        XCTAssertEqual(gaps, 1)

        _ = await left.web.evaluate("(window.scrollTo(0, 600), true)")
        await waitUntil("the other side follows") {
            (await right.web.evaluate("Math.abs(window.scrollY - 600) < 2") as? Bool) == true
        }

        model.setMarkDifferences(false)
        await waitUntil("documents back") {
            (await right.web.evaluate("document.querySelector('.md') !== null") as? Bool) == true
        }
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

    // MARK: Key failure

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
