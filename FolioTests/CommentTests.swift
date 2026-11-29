import XCTest
@testable import Folio

final class KaniFormatTests: XCTestCase {
    private let sample = """
    这一季度的活跃用户增长了 38%。

    <!-- kani #a3f9 open
    > 增长了 38%
    @ruru 2026-11-26 14:02: 这个数字是哪个口径？
    @claude: 口径一致。
    第二段 --\\> 还在
    -->

    下一段
    """

    func testParse() {
        let parsed = KaniFormat.parse(sample)
        XCTAssertEqual(parsed.threads.count, 1)
        let t = parsed.threads[0]
        XCTAssertEqual(t.id, "a3f9")
        XCTAssertEqual(t.status, .open)
        XCTAssertEqual(t.quote, "增长了 38%")
        XCTAssertEqual(t.lines, 2..<8)
        XCTAssertEqual(t.messages, [
            .init(author: "ruru", date: "2026-11-26 14:02", text: "这个数字是哪个口径？"),
            .init(author: "claude", date: nil, text: "口径一致。\n第二段 --> 还在")
        ])
    }

    func testShortFormAndBrokenAndFences() {
        let text = "a\n\n<!-- kani: 这里要改 -->\n\n```\n<!-- kani #zzzz open\n@x: no\n-->\n```\n\n<!-- kani #b1b1 done\n@y: never closed"
        let parsed = KaniFormat.parse(text)
        XCTAssertEqual(parsed.threads.count, 1, "the one in the code block isn't a comment")
        XCTAssertTrue(parsed.threads[0].short)
        XCTAssertEqual(parsed.threads[0].messages, [.init(author: KaniFormat.unknownAuthor, date: nil, text: "这里要改")])
        XCTAssertEqual(parsed.broken, [10])
    }

    func testRoundTripOfAwkwardContent() {
        let text = "x -->y\n\n@not an author\n> not a quote\n\\ backslash\n| a | b |\n`code`"
        let t = KaniThread(id: "q1w2", status: .done, quote: "a --> b", messages: [.init(author: "ruru", date: "2026-11-28 10:00", text: text)])
        let written = (["para", ""] + KaniFormat.block(t)).joined(separator: "\n")
        let back = KaniFormat.parse(written).threads[0]
        XCTAssertEqual(back.messages, t.messages)
        XCTAssertEqual(back.quote, t.quote)
        XCTAssertEqual(back.status, .done)
        XCTAssertFalse(written.dropFirst(10).dropLast(3).contains("-->"))
    }

    private func adding(_ text: String, after line: Int) -> String {
        let t = KaniThread(id: "n3w0", status: .open, quote: "q", messages: [.init(author: "ruru", date: nil, text: "hi")])
        return KaniFormat.adding(t, to: text, after: line)
    }

    func testPlacement() {
        let block = "<!-- kani #n3w0 open\n> q\n@ruru: hi\n-->"
        // A paragraph: after it, a blank line on each side.
        XCTAssertEqual(adding("one\ntwo\n\nnext", after: 0), "one\ntwo\n\n\(block)\n\nnext")
        // A heading is one line.
        XCTAssertEqual(adding("# T\nbody", after: 0), "# T\n\n\(block)\n\nbody")
        // A list item: right after the item and its children, indented to its content, no blank lines.
        let list = "- a\n- b\n  - c\n- d"
        let indented = block.split(separator: "\n").map { "  " + $0 }.joined(separator: "\n")
        XCTAssertEqual(adding(list, after: 1), "- a\n- b\n  - c\n\(indented)\n- d")
        // In a code block: after the fence.
        XCTAssertEqual(adding("```\ncode\n```\nafter", after: 1), "```\ncode\n```\n\n\(block)\n\nafter")
        // A table is a block: after its last row.
        XCTAssertEqual(adding("| a |\n|---|\n| 1 |\n\nz", after: 2), "| a |\n|---|\n| 1 |\n\n\(block)\n\nz")
        // At the end of the file, before its last line break.
        XCTAssertEqual(adding("last\n", after: 0), "last\n\n\(block)\n")
        // A second comment on the same block goes after the first.
        let once = adding("p\n\nq", after: 0)
        let twice = KaniFormat.adding(KaniThread(id: "zz99", status: .open, quote: nil, messages: [.init(author: "a", date: nil, text: "b")]),
                                      to: once, after: 0)
        XCTAssertEqual(KaniFormat.parse(twice).threads.map(\.id), ["n3w0", "zz99"])
    }

    func testChangeAndRemove() throws {
        let replied = try XCTUnwrap(KaniFormat.changing("a3f9", in: sample) { t in
            var t = t
            t.messages.append(.init(author: "ruru", date: nil, text: "好"))
            return t
        })
        XCTAssertEqual(KaniFormat.parse(replied).threads[0].messages.last?.text, "好")
        let removed = try XCTUnwrap(KaniFormat.changing("a3f9", in: sample) { _ in nil })
        XCTAssertEqual(removed, "这一季度的活跃用户增长了 38%。\n\n下一段")
        XCTAssertEqual(KaniFormat.stripped(sample), removed)
        XCTAssertNil(KaniFormat.changing("nope", in: sample) { $0 })
    }

    func testCRLFTextHasItsThreads() {
        let crlf = sample.replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertEqual(KaniFormat.parse(crlf).threads.map(\.id), ["a3f9"])
        XCTAssertEqual(KaniFormat.parse(crlf).threads.first?.lines, 2..<8)
    }

    func testPlacementInListsAndAfterHashParagraphs() {
        let block = "<!-- kani #n3w0 open\n> q\n@ruru: hi\n-->"
        let indented = block.split(separator: "\n").map { "   " + $0 }.joined(separator: "\n")
        // A code block inside a list item: the comment stays in the item, the list stays one list.
        let list = "1. Step:\n   ```bash\n   npm i\n   ```\n2. Next"
        XCTAssertEqual(adding(list, after: 2), "1. Step:\n   ```bash\n   npm i\n   ```\n\(indented)\n2. Next")
        // "#话题#" starts a paragraph, not a heading: the comment goes after the whole paragraph.
        XCTAssertEqual(adding("#话题# 这一段\n第二行\n\nnext", after: 0), "#话题# 这一段\n第二行\n\n\(block)\n\nnext")
        XCTAssertTrue(KaniFormat.isHeading("## 标题"))
        XCTAssertTrue(KaniFormat.isHeading("#"))
        XCTAssertFalse(KaniFormat.isHeading("#话题#"))
        XCTAssertFalse(KaniFormat.isHeading("    # code"))
    }

    func testAShortBlockIsTheSameOnlyWhileItSaysTheSame() {
        let text = "a\n\n<!-- kani: 这里要改 -->\n\nb"
        let t = KaniFormat.parse(text).threads[0]
        XCTAssertTrue(CommentThreads.same(t, in: text))
        XCTAssertFalse(CommentThreads.same(t, in: "a\n\n<!-- kani: 另一条 -->\n\nb"), "another block now at that line")
        XCTAssertFalse(CommentThreads.same(t, in: "a\n\nb"))
    }

    /// A block pasted twice (or two from a merge) has the same id: reading it again must not crash.
    func testRepeatedIdsDontCrash() {
        let block = "<!-- kani #a3f9 open\n@ruru: x\n-->"
        let text = "p\n\n\(block)\n\n\(block.replacingOccurrences(of: "a3f9", with: "A3F9"))\n"
        let threads = KaniFormat.parse(text).threads
        XCTAssertEqual(threads.map(\.id), ["a3f9", "a3f9"])
        XCTAssertEqual(CommentThreads.byID(threads)["a3f9"]?.lines, threads[0].lines)
    }

    func testReopenFindsTheQuote() {
        let text = "intro\n\n这一季度的活跃用户增长了 38%。\n\nend"
        XCTAssertEqual(KaniFormat.reopenLine(text, quote: "增长了 38%", line: 0), 2)
        XCTAssertEqual(KaniFormat.reopenLine(text, quote: "gone", line: 4), 4)
        XCTAssertEqual(KaniFormat.quote("a\n b   c"), "a b c")
        // Long selections (> 80 chars) use head-tail anchor form `<≤36> … <≤36>`, never legacy trailing `…`.
        let long = String(repeating: "头", count: 45) + String(repeating: "尾", count: 55)
        let q = KaniFormat.quote(long)
        XCTAssertLessThanOrEqual(q.count, KaniFormat.quoteLimit)
        XCTAssertTrue(q.contains(KaniFormat.anchorSeparator))
        XCTAssertTrue(q.hasPrefix(String(repeating: "头", count: 36) + " … "))
        XCTAssertTrue(q.hasSuffix(" … " + String(repeating: "尾", count: 36)))
        XCTAssertFalse(q.hasSuffix("…"))
    }
}

/// Comments in a real reading window: written into the file, shown on the page, and an agent's reply picked up.
@MainActor
final class CommentEndToEndTests: XCTestCase {
    let folder = TempFolder()
    private var controller: ReaderWindowController?

    override func setUp() async throws {
        Prefs.reviewMode = false
    }

    override func tearDown() async throws {
        CommentPopover.close()
        CommentComposer.close()
        Prefs.reviewMode = false
        controller?.close()
        controller = nil
        WelcomeWindowController.close()
    }

    func testCommentReplyAndResolve() async throws {
        let url = folder.write("report.md", "# Q3\n\n这一季度的活跃用户增长了 38%。\n\n下一段\n")
        let controller = ReaderWindowController(model: ReaderModel(url: url))
        controller.showWindow(nil)
        self.controller = controller
        let model = controller.model
        await waitUntil("loaded") { model.content == .text }
        let comments = model.focused.comments

        comments.add("这个数字是哪个口径？", quote: "增长了 38%", line: 2)
        XCTAssertTrue(Prefs.reviewMode, "creating a comment auto-enables review mode")
        let written = try String(contentsOf: url, encoding: .utf8)
        let id = try XCTUnwrap(comments.threads.first?.id)
        XCTAssertTrue(written.hasPrefix("# Q3\n\n这一季度的活跃用户增长了 38%。\n\n<!-- kani #\(id) open\n> 增长了 38%\n@\(Prefs.commentAuthor) "))
        XCTAssertTrue(written.hasSuffix("这个数字是哪个口径？\n-->\n\n下一段\n"))
        await waitUntil("bubble") {
            (await model.web.evaluate("document.querySelectorAll('.kani-pin').length === 1 && document.querySelectorAll('.kani-mark').length >= 1") as? Bool) == true
        }

        // Turning review mode off clears all in-page marks and pins completely (D2).
        model.toggleReviewMode()
        await waitUntil("clean reading view") {
            (await model.web.evaluate("document.querySelectorAll('.kani-pin, .kani-mark').length === 0") as? Bool) == true
        }
        model.toggleReviewMode()
        await waitUntil("restored in review mode") {
            (await model.web.evaluate("document.querySelectorAll('.kani-pin').length === 1") as? Bool) == true
        }

        // An agent answers in the file.
        folder.replaceAtomically("report.md", written.replacingOccurrences(of: "\n-->", with: "\n@claude: 口径一致，按月活算。\n-->"))
        await waitUntil("reply read") { comments.threads.first?.messages.count == 2 }
        XCTAssertTrue(comments.hasUnread)
        await waitUntil("unread bubble") {
            (await model.web.evaluate("document.querySelector('.kani-pin.unread') !== null") as? Bool) == true
        }

        comments.resolve(id)
        let clean = "# Q3\n\n这一季度的活跃用户增长了 38%。\n\n下一段\n"
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), clean)
        XCTAssertEqual(comments.archived.first?.thread?.messages.last?.author, "claude")
        XCTAssertTrue(comments.removed.isEmpty, "taken out by Folio, not removed")

        // An agent deletes a block against the convention: it can be put back.
        comments.add("下一段要改", quote: "下一段", line: 4)
        await waitUntil("second written") { comments.threads.count == 1 }
        folder.replaceAtomically("report.md", clean)
        await waitUntil("removal noticed") { comments.removed.count == 1 }
        comments.restore(comments.removed[0])
        XCTAssertEqual(KaniFormat.parse(try String(contentsOf: url, encoding: .utf8)).threads.first?.messages.first?.text, "下一段要改")
        await waitUntil("restored") { comments.removed.isEmpty }
    }
}

@MainActor
final class CommentConventionTests: XCTestCase {
    func testAppendedOnce() throws {
        XCTAssertEqual(CommentConvention.appended(to: nil), CommentConvention.text + "\n")
        let once = try XCTUnwrap(CommentConvention.appended(to: "# AGENTS.md\n- rule"))
        XCTAssertTrue(once.hasPrefix("# AGENTS.md\n- rule\n\n" + CommentConvention.heading))
        XCTAssertNil(CommentConvention.appended(to: once))
    }
}
