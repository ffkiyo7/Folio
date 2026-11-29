import XCTest
@testable import Folio

/// Text written with the caret as "|", or a selection as "«…»".
private func parse(_ marked: String) -> (NSString, NSRange) {
    let ns = marked as NSString
    if case let open = ns.range(of: "«"), open.location != NSNotFound {
        let close = ns.range(of: "»")
        let text = marked.replacingOccurrences(of: "«", with: "").replacingOccurrences(of: "»", with: "")
        return (text as NSString, NSRange(location: open.location, length: close.location - open.location - 1))
    }
    let caret = ns.range(of: "|").location
    return (marked.replacingOccurrences(of: "|", with: "") as NSString, NSRange(location: caret, length: 0))
}

/// The edit applied, with the selection marked the same way.
private func applied(_ edit: TextEdit?, to text: NSString) -> String? {
    guard let edit else { return nil }
    let result = NSMutableString(string: text)
    result.replaceCharacters(in: edit.range, with: edit.replacement)
    if edit.selection.length == 0 {
        result.insert("|", at: edit.selection.location)
    } else {
        result.insert("»", at: edit.selection.location + edit.selection.length)
        result.insert("«", at: edit.selection.location)
    }
    return result as String
}

final class MarkdownEditingTests: XCTestCase {
    private func newline(_ s: String) -> String? {
        let (t, sel) = parse(s)
        return applied(MarkdownEditing.newline(t, selection: sel), to: t)
    }

    func testReturnContinuesListsAndQuotes() {
        XCTAssertEqual(newline("- one|"), "- one\n- |")
        XCTAssertEqual(newline("  * one|"), "  * one\n  * |")
        XCTAssertEqual(newline("9. nine|"), "9. nine\n10. |")
        XCTAssertEqual(newline("1) one|"), "1) one\n2) |")
        XCTAssertEqual(newline("- [x] done|"), "- [x] done\n- [ ] |")
        XCTAssertEqual(newline("> quoted|"), "> quoted\n> |")
        // An empty item ends the list.
        XCTAssertEqual(newline("- one\n- |"), "- one\n|")
        // Plain text and code blocks are left to the text view.
        XCTAssertNil(newline("plain|"))
        XCTAssertNil(newline("```\n- in code|"))
    }

    func testReturnAfterAQuoteWithoutSpaceKeepsTheLine() {
        XCTAssertEqual(newline(">x|"), ">x\n> |")
        XCTAssertEqual(newline(">>x|"), ">>x\n>> |")
        XCTAssertEqual(newline("> |"), "|", "an empty quote line still ends the quote")
    }

    func testReturnClosesAFenceJustOpened() {
        XCTAssertEqual(newline("```swift|"), "```swift\n|\n```")
        XCTAssertNil(newline("```swift\nlet a = 1\n```|"), "a closing fence isn't opened again")
    }

    func testTabMovesAnItemWithItsChildren() {
        let (t, sel) = parse("- a\n- b|\n  - c\n- d")
        XCTAssertEqual(applied(MarkdownEditing.indent(t, selection: sel, outdent: false, unit: "  "), to: t),
                       "- a\n  - b|\n    - c\n- d")
        let (t2, sel2) = parse("- a\n  - b|")
        XCTAssertEqual(applied(MarkdownEditing.indent(t2, selection: sel2, outdent: true, unit: "  "), to: t2), "- a\n- b|")
    }

    func testIndentUnitFollowsTheFile() {
        XCTAssertEqual(MarkdownEditing.indentUnit("- a\n    - b\n"), "    ")
        XCTAssertEqual(MarkdownEditing.indentUnit("- a\n\t- b\n\t- c\n"), "\t")
        XCTAssertEqual(MarkdownEditing.indentUnit("no indent"), "  ")
    }

    func testBoldAndItalicToggle() {
        func toggle(_ s: String, _ m: String) -> String? {
            let (t, sel) = parse(s)
            return applied(MarkdownEditing.toggle(t, selection: sel, marker: m), to: t)
        }
        XCTAssertEqual(toggle("a «word» b", "**"), "a **«word»** b")
        XCTAssertEqual(toggle("a **«word»** b", "**"), "a «word» b")
        XCTAssertEqual(toggle("a wo|rd b", "*"), "a *«word»* b", "the word at the caret")
        XCTAssertEqual(toggle("a *«word»* b", "*"), "a «word» b")
        // Bold text isn't italic: ⌘I adds a star rather than taking one of the two.
        XCTAssertEqual(toggle("**«word»**", "*"), "***«word»***")
        XCTAssertEqual(toggle("«**word**»", "**"), "«word»")
    }

    func testLinks() {
        func link(_ s: String) -> String? {
            let (t, sel) = parse(s)
            return applied(MarkdownEditing.link(t, selection: sel), to: t)
        }
        XCTAssertEqual(link("see «docs»"), "see [docs](|)")
        XCTAssertEqual(link("«https://example.com»"), "[|](https://example.com)")
        XCTAssertEqual(link("|"), "[|]()")
        let (t, sel) = parse("read «this» now")
        XCTAssertEqual(applied(MarkdownEditing.pasteLink(t, selection: sel, pasted: "https://example.com/a"), to: t),
                       "read [this](https://example.com/a)| now")
        XCTAssertNil(MarkdownEditing.pasteLink(t, selection: sel, pasted: "not a url"))
    }

    func testMoveLines() {
        func move(_ s: String, up: Bool) -> String? {
            let (t, sel) = parse(s)
            return applied(MarkdownEditing.moveLines(t, selection: sel, up: up), to: t)
        }
        XCTAssertEqual(move("a\nb|\nc", up: true), "b|\na\nc")
        XCTAssertEqual(move("a\nb|\nc", up: false), "a\nc\nb|")
        XCTAssertEqual(move("a\nb\nc|", up: true), "a\nc|\nb")
        XCTAssertNil(move("a|\nb", up: true))
        XCTAssertNil(move("a\nb|", up: false))
    }

    func testPairsAndWrapping() {
        func typed(_ s: String, _ c: String) -> String? {
            let (t, sel) = parse(s)
            return applied(sel.length > 0 ? MarkdownEditing.wrap(t, selection: sel, typed: c) : MarkdownEditing.autoPair(t, selection: sel, typed: c), to: t)
        }
        XCTAssertEqual(typed("a |", "("), "a (|)")
        XCTAssertEqual(typed("a (|)", ")"), "a ()|", "steps over its partner")
        XCTAssertNil(typed("a |word", "("), "not before a word")
        XCTAssertEqual(typed("a «b» c", "`"), "a `«b»` c")
        XCTAssertEqual(typed("«b»", "*"), "*«b»*")
    }
}

final class MarkdownSyntaxTests: XCTestCase {
    private func styles(_ line: String, state: BlockState = .normal) -> [SyntaxStyle] {
        MarkdownSyntax.line(line, state: state).0.spans.map(\.style)
    }

    func testBlocks() {
        let (heading, _) = MarkdownSyntax.line("## Title", state: .normal)
        XCTAssertTrue(heading.heading)
        var (_, state) = MarkdownSyntax.line("```swift", state: .normal)
        XCTAssertEqual(state, .fence(marker: "```", language: "swift"))
        XCTAssertTrue(styles("let x = \"s\"", state: state).contains(.keyword))
        XCTAssertTrue(styles("let x = \"s\"", state: state).contains(.string))
        (_, state) = MarkdownSyntax.line("```", state: state)
        XCTAssertEqual(state, .normal)
        (_, state) = MarkdownSyntax.line("---", state: .start)
        XCTAssertEqual(state, .frontMatter)
    }

    func testInline() {
        XCTAssertTrue(styles("a **bold** b").contains(.bold))
        XCTAssertTrue(styles("a *it* b").contains(.italic))
        XCTAssertTrue(styles("run `make` now").contains(.code))
        XCTAssertTrue(styles("see [docs](a.md)").contains(.linkText))
        let missing = MarkdownSyntax.line("see [docs](gone.md)", state: .normal, exists: { _ in false }).0
        XCTAssertTrue(missing.spans.contains { $0.style == .missingPath })
    }

    func testQuoteWithoutSpace() {
        let (bare, _) = MarkdownSyntax.line(">", state: .normal)
        XCTAssertEqual(bare.spans, [SyntaxSpan(range: NSRange(location: 0, length: 1), style: .dim)])
        XCTAssertEqual(bare.hanging, 1)
        let (tight, _) = MarkdownSyntax.line(">**b**", state: .normal)
        XCTAssertTrue(tight.spans.contains { $0.style == .bold })
    }

    func testPathsInText() {
        let text = "写进docs/editing-spec.md 和 ~/a/b.txt，不含 http://x.com/a.md" as NSString
        let found = PathLinks.candidates(in: text, range: NSRange(location: 0, length: text.length)).map(text.substring)
        XCTAssertTrue(found.contains("docs/editing-spec.md"))
        XCTAssertTrue(found.contains("~/a/b.txt"))
        XCTAssertEqual(PathLinks.target(in: "open [it](../a.md#x) now", at: 7), "../a.md#x")
        XCTAssertEqual(PathLinks.fragment("a.md#%E4%BF%9D%E5%AD%98"), "保存")
    }

    func testResolveAndRelative() throws {
        let folder = TempFolder()
        let file = folder.write("a b.md", "x")
        try FileManager.default.createDirectory(at: folder.url.appendingPathComponent("sub"), withIntermediateDirectories: true)
        let sub = folder.url.appendingPathComponent("sub")
        XCTAssertEqual(PathLinks.resolve("a b.md", folder: sub, root: folder.url), file, "found from the root")
        XCTAssertEqual(PathLinks.resolve("a%20b.md#x", folder: folder.url, root: nil), file)
        XCTAssertNil(PathLinks.resolve("nope.md", folder: folder.url, root: nil))
        XCTAssertEqual(PathLinks.relative(from: sub, to: file), "../a%20b.md")
    }

    func testCountsAndSpelling() {
        XCTAssertEqual(TextStats.count("Hello world").words, 2)
        XCTAssertEqual(TextStats.count("编辑功能 is here").words, 6)
        XCTAssertEqual(TextStats.count("a b").characters, 2)
        XCTAssertEqual(TextStats.count("").minutes, 0)
        XCTAssertTrue(TextStats.skipsSpelling("camelCase"))
        XCTAssertTrue(TextStats.skipsSpelling("snake_case"))
        XCTAssertTrue(TextStats.skipsSpelling("中文"))
        XCTAssertFalse(TextStats.skipsSpelling("hello"))
    }

    @MainActor
    func testSourceOutline() {
        let text = "# Title\n\n## One\n\n```\n# not a heading\n```\n\nTwo\n---\n"
        XCTAssertEqual(SourceOutline.headings(text).map(\.line), [0, 2, 8])
        let items = SourceOutline.items(text)
        XCTAssertEqual(items.map(\.text), ["One", "Two"], "a single H1 is the title")
        XCTAssertEqual(items.first.flatMap { SourceOutline.line(of: $0.id) }, 2)
    }
}

@MainActor
final class SavingTests: XCTestCase {
    func testFormatRoundTrips() throws {
        let folder = TempFolder()
        let cases: [(String, Data)] = [
            ("crlf.txt", Data("a\r\nb\r\n".utf8)),
            ("bom.txt", Data([0xEF, 0xBB, 0xBF]) + Data("a\nb".utf8)),
            ("utf16.txt", Data([0xFF, 0xFE]) + "第一行\n第二行".data(using: .utf16LittleEndian)!),
            ("gb.txt", "中文内容\n第二行".data(using: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))))!),
        ]
        for (name, data) in cases {
            let url = folder.write(name, data: data)
            guard case .text(let loaded) = TextLoader.load(url, forceText: false) else { return XCTFail(name) }
            let format = TextFormat(loaded)
            let buffer = TextFormat.normalize(loaded.text)
            XCTAssertFalse(buffer.contains("\r"), name)
            XCTAssertEqual(format.encode(buffer), data, name)
        }
        XCTAssertEqual(TextFormat.lineEnding(of: "a\r\nb\r\nc\n"), .crlf, "the most used one")
        XCTAssertNil(TextFormat(encoding: .ascii, bom: false, lineEnding: .lf).encode("中"))
    }

    func testSaveKeepsLinkAndPermissionsAndRefusesUnseenChanges() throws {
        let folder = TempFolder()
        let real = folder.write("real.md", "one\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: real.path)
        let link = folder.url.appendingPathComponent("link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        let base = textHash("one\n")
        let outcome = try SafeWriter.save("two\n", format: .plain, to: link, baseHash: base)
        XCTAssertEqual(outcome, .saved(hash: textHash("two\n")))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), real.path, "still a link")
        XCTAssertEqual(try String(contentsOf: real, encoding: .utf8), "two\n")
        let mode = try FileManager.default.attributesOfItem(atPath: real.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o640)

        // Someone else wrote meanwhile: nothing is written, their text comes back.
        folder.replaceAtomically("real.md", "theirs\n")
        XCTAssertEqual(try SafeWriter.save("mine\n", format: .plain, to: real, baseHash: textHash("two\n")), .changedOnDisk("theirs\n"))
        XCTAssertEqual(try String(contentsOf: real, encoding: .utf8), "theirs\n")

        XCTAssertThrowsError(try SafeWriter.save("x", format: .plain, to: folder.url.appendingPathComponent("gone/a.md"), baseHash: nil)) {
            XCTAssertEqual($0 as? SafeWriter.Failure, .folderGone)
        }
    }

    func testLatin1FileSavesAgainstTheVersionItWasReadAs() throws {
        let folder = TempFolder()
        let url = folder.write("cafe.md", data: Data([0x63, 0x61, 0x66, 0xE9, 0x0A, 0xFF, 0x0A])) // "café\nÿ\n"
        guard case .text(let loaded) = TextLoader.load(url, forceText: false) else { return XCTFail("not text") }
        XCTAssertEqual(loaded.encoding, .isoLatin1)
        let format = TextFormat(loaded)
        let outcome = try SafeWriter.save("café\nÿ\nnew\n", format: format, to: url, baseHash: textHash(loaded.text))
        XCTAssertEqual(outcome, .saved(hash: textHash("café\nÿ\nnew\n")))
        XCTAssertEqual(try Data(contentsOf: url), Data([0x63, 0x61, 0x66, 0xE9, 0x0A, 0xFF, 0x0A, 0x6E, 0x65, 0x77, 0x0A]))
    }

    func testPastedLineBreaksBecomeTheBuffers() {
        XCTAssertEqual(SourceEditor.normalizeBreaks("x\r\ny\rz\u{2028}w\u{2029}v"), "x\ny\nz\nw\nv")
        XCTAssertEqual(SourceEditor.normalizeBreaks("plain\n"), "plain\n")
        // A stray "\r" in the buffer isn't written as "\r\r\n".
        let crlf = TextFormat(encoding: .utf8, bom: false, lineEnding: .crlf)
        XCTAssertEqual(crlf.encode("x\r\ny"), Data("x\r\ny".utf8))
    }

    func testMerge() {
        let base = "a\nb\nc\nd\ne"
        // Different lines: both changes kept; the lines that came from disk are reported.
        XCTAssertEqual(Merge3.merge(base: base, ours: "A\nb\nc\nd\ne", theirs: "a\nb\nc\nd\nE"), .merged("A\nb\nc\nd\nE", theirs: [4..<5]))
        XCTAssertEqual(Merge3.merge(base: base, ours: base + "\nf", theirs: "a\nb\nX\nd\ne"), .merged("a\nb\nX\nd\ne\nf", theirs: [2..<3]))
        // The same line changed on both sides.
        XCTAssertEqual(Merge3.merge(base: base, ours: "a\nB\nc\nd\ne", theirs: "a\nb2\nc\nd\ne"), .conflict)
        // The same change on both sides is taken once.
        XCTAssertEqual(Merge3.merge(base: base, ours: "a\nB\nc\nd\ne", theirs: "a\nB\nc\nd\ne"), .merged("a\nB\nc\nd\ne", theirs: []))
        // Inserts at the same place conflict; next to each other they don't.
        XCTAssertEqual(Merge3.merge(base: base, ours: "a\nx\nb\nc\nd\ne", theirs: "a\ny\nb\nc\nd\ne"), .conflict)
        XCTAssertEqual(Merge3.merge(base: base, ours: "a\nB\nc\nd\ne", theirs: "a\nb\nC\nd\ne"), .merged("a\nB\nC\nd\ne", theirs: [2..<3]))
    }

    func testChangeMarks() {
        let marks = EditSession.marks(from: "a\nb\nc\nd", to: "a\nB\nc\nnew\nd")
        XCTAssertEqual(marks, [1: .modified, 3: .added])
        XCTAssertEqual(EditSession.marks(from: "a\nb\nc", to: "a\nc"), [0: .removedBelow])
        XCTAssertEqual(EditSession.changedLines(from: "a\nb", to: "a\nx\ny\nb\nz"), [1..<3, 4..<5])
    }

    func testEditorKeepsTheCaretLineAcrossChanges() {
        XCTAssertEqual(SourceEditor.mapLine(3, from: "a\nb\nc\nd\ne", to: "new\na\nb\nc\nd\ne"), 4)
        XCTAssertEqual(SourceEditor.mapLine(1, from: "a\nb\nc", to: "a\nB\nc"), 1)
    }

    @MainActor
    func testDrafts() {
        let folder = TempFolder()
        let drafts = Drafts(folder: folder.url)
        let draft = Drafts.Draft(path: "/x/a.md", text: "unsaved", baseHash: "h", saved: Date(timeIntervalSince1970: 100))
        drafts.save(draft)
        XCTAssertEqual(drafts.load("/x/a.md"), draft)
        XCTAssertNil(drafts.load("/x/b.md"))
        drafts.remove("/x/a.md")
        XCTAssertNil(drafts.load("/x/a.md"))
    }

    /// A draft from before a crash, the file changed on disk since: 恢复 merges, or shows the conflict.
    @MainActor
    func testRestoringADraftMergesWithTheDisk() {
        let folder = TempFolder()
        let url = folder.write("spec.md", "a\nb\nC")
        func session(draft text: String, base: String) -> EditSession {
            Drafts.shared.save(Drafts.Draft(path: url.path, text: text, baseHash: textHash(base), base: base, saved: .now))
            return EditSession(url: url, text: "a\nb\nC", format: .plain, markdown: true, root: nil)
        }
        let merged = session(draft: "A\nb\nc", base: "a\nb\nc")
        XCTAssertEqual(merged.banner, .draft)
        merged.restoreDraft()
        XCTAssertEqual(merged.text, "A\nb\nC", "the draft's change and the disk's")
        XCTAssertTrue(merged.isDirty)
        XCTAssertNil(merged.banner)
        merged.discard()

        let conflict = session(draft: "a\nb\nX", base: "a\nb\nc")
        conflict.restoreDraft()
        XCTAssertEqual(conflict.banner, .conflict)
        XCTAssertEqual(conflict.text, "a\nb\nX")
        XCTAssertEqual(conflict.diffOther, "a\nb\nC")
        XCTAssertEqual(conflict.save(), .notSaved, "nothing written over the disk's version")
        conflict.discard()
        Drafts.shared.remove(url.path)
    }

    /// While the draft banner waits, nothing but 恢复 and 丢弃 touches the draft on disk.
    @MainActor
    func testTheDraftOnDiskWaitsForTheBanner() {
        let folder = TempFolder()
        let url = folder.write("spec.md", "a\nb")
        Drafts.shared.save(Drafts.Draft(path: url.path, text: "unsaved", baseHash: textHash("a\nb"), base: "a\nb", saved: .now))
        let session = EditSession(url: url, text: "a\nb", format: .plain, markdown: true, root: nil)
        XCTAssertEqual(session.banner, .draft)
        session.diskChanged("a\nb\nc")
        XCTAssertEqual(session.save(), .saved)
        XCTAssertEqual(Drafts.shared.load(url.path)?.text, "unsaved")
        session.close()
        XCTAssertEqual(Drafts.shared.load(url.path)?.text, "unsaved")
        session.dropDraft()
        XCTAssertNil(Drafts.shared.load(url.path))
    }
}

final class MarkdownTableTests: XCTestCase {
    private func run(_ text: String, caret: String = "^", _ f: (NSString, NSRange) -> TextEdit?) -> String? {
        let at = (text as NSString).range(of: caret).location
        let clean = (text as NSString).replacingCharacters(in: NSRange(location: at, length: caret.utf16.count), with: "") as NSString
        guard let edit = f(clean, NSRange(location: at, length: 0)) else { return nil }
        let out = NSMutableString(string: clean.replacingCharacters(in: edit.range, with: edit.replacement))
        out.insert("^", at: edit.selection.location)
        if edit.selection.length > 0 { out.insert("$", at: edit.selection.location + 1 + edit.selection.length) }
        return out as String
    }

    func testAlignChangesOnlySpaces() {
        let lines = ["| 名称 | 说明|", "|:--|--:|", "| a | 很长的一段说明 |", "|b|`x|y`|"]
        let aligned = MarkdownTable.aligned(lines)
        XCTAssertEqual(aligned, [
            "| 名称 | 说明           |",
            "| :--- | -------------: |",
            "| a    | 很长的一段说明 |",
            "| b    | `x|y`          |"
        ])
        for (a, b) in zip(lines, aligned) {
            XCTAssertEqual(a.filter { $0 != " " && $0 != "-" }, b.filter { $0 != " " && $0 != "-" })
        }
        XCTAssertEqual(MarkdownTable.aligned(aligned), aligned)
        // A row with more cells than the header: the table is left as written, the header gets no column.
        let uneven = ["| a | b |", "|---|---|", "| 1 | 2 | 3 |"]
        XCTAssertEqual(MarkdownTable.aligned(uneven), uneven)
    }

    /// Only a table typed in is lined up when the caret leaves it: not one a change from disk (replaceAll) touched,
    /// and not one the caret only passed through.
    @MainActor
    func testOnlyATableTypedInIsLinedUp() {
        let compact = "x\n\n|a|b|\n|-|-|\n|1|2|\n\ny"
        let editor = SourceEditor(text: compact, markdown: true, fontSize: 15, folder: FileManager.default.temporaryDirectory, root: nil)
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        func caret(_ at: Int) { editor.textView.setSelectedRange(NSRange(location: at, length: 0)); settle() }
        let inTable = (compact as NSString).range(of: "|1").location + 1

        caret(inTable)
        caret(0)
        XCTAssertEqual(editor.text, compact, "passing through changes nothing")

        let fromDisk = compact.replacingOccurrences(of: "|1|2|", with: "|1|3|")
        editor.replaceAll(with: fromDisk, actionName: "外部改动")
        settle()
        caret(0)
        XCTAssertEqual(editor.text, fromDisk, "a change from disk isn't lined up")

        caret(inTable)
        editor.textView.insertText("0", replacementRange: editor.textView.selectedRange())
        settle()
        caret(0)
        XCTAssertTrue(editor.text.contains("| a   | b   |"), editor.text)
    }

    func testWideTableSkipsAutoAlign() {
        let wide = """
        ## 5. 改动

        | 层级 | 文件 | 改动内容 |
        |---|---|---|
        | **Web 前端** | `tools/web/src/comments.js` | \(String(repeating: "很长的改动内容说明", count: 12)) |
        """ as NSString
        let tablePos = wide.range(of: "| **Web").location
        XCTAssertNil(MarkdownTable.align(wide, at: tablePos, selection: NSRange(location: 0, length: 0)),
                     "wide tables (> 80 cols) stay compact instead of wrapping delimiter dashes across many lines")

        let compact = "| a | b|\n|---|---|\n| 1 | 222 |" as NSString
        let edit = MarkdownTable.align(compact, at: 0, selection: NSRange(location: compact.length, length: 0))
        XCTAssertNotNil(edit, "narrow tables still align when edited")
    }

    @MainActor
    func testLeavingTableWithoutEditingDoesNotModifyText() async {
        let doc = "## 标题\n\n| a | b|\n|---|---|\n| 1 | 222 |\n"
        let editor = SourceEditor(text: doc, markdown: true, fontSize: 15,
                                  folder: FileManager.default.temporaryDirectory, root: nil)
        let tablePos = (doc as NSString).range(of: "| 1").location
        // Pure pointer navigation into a table and out to the blank line above must not rewrite the table.
        editor.textView.setSelectedRange(NSRange(location: tablePos, length: 0))
        editor.textView.setSelectedRange(NSRange(location: 6, length: 0))
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(editor.text, doc, "clicking out of an untouched table must leave it unchanged")

        // Editing inside a compact table and leaving DOES align it.
        editor.textView.setSelectedRange(NSRange(location: tablePos + 2, length: 0))
        editor.textView.insertText("0", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.textView.setSelectedRange(NSRange(location: 0, length: 0))
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(editor.text.contains("| a   | b   |"), "edited compact table aligns when caret leaves")
    }

    func testTabMovesBetweenCellsAndAddsARow() {
        let table = "| a | b |\n|---|---|\n| 1^ | 2 |\nafter"
        XCTAssertEqual(run(table) { MarkdownTable.tab($0, selection: $1, back: false) }, "| a | b |\n|---|---|\n| 1 | ^2$ |\nafter")
        XCTAssertEqual(run(table) { MarkdownTable.tab($0, selection: $1, back: true) }, "| a | ^b$ |\n|---|---|\n| 1 | 2 |\nafter")
        XCTAssertEqual(run("| a | b |\n|---|---|\n| 1 | 2^ |") { MarkdownTable.tab($0, selection: $1, back: false) },
                       "| a | b |\n|---|---|\n| 1 | 2 |\n| ^ |  |")
        XCTAssertNil(run("not | a table^") { MarkdownTable.tab($0, selection: $1, back: false) })
    }

    func testReturnAddsARowAndLeavesFromAnEmptyOne() {
        XCTAssertEqual(run("| a | b |\n|---|---|\n| 1^ | 2 |") { MarkdownTable.newline($0, selection: $1) },
                       "| a | b |\n|---|---|\n| 1 | 2 |\n| ^ |  |")
        XCTAssertEqual(run("| a | b |\n|---|---|\n| 1 | 2 |\n| ^ |  |") { MarkdownTable.newline($0, selection: $1) },
                       "| a | b |\n|---|---|\n| 1 | 2 |\n^")
        XCTAssertNil(run("```\n| a |\n|---|\n| ^ |\n```") { MarkdownTable.newline($0, selection: $1) }, "not in a code block")
    }
}

final class RichPasteTests: XCTestCase {
    func testWebPageBecomesMarkdown() {
        let html = """
        <html><body><h2>安装</h2><p>先运行 <code>npm i</code>，再看<a href="https://x.dev/docs">文档</a>。<b>注意</b>：<i>别</i>跳过。</p>
        <ul><li>一<ul><li>一点一</li></ul></li><li>二</li></ul>
        <ol><li>first</li><li>second</li></ol>
        <blockquote><p>引用</p></blockquote>
        <table><tr><th>名称</th><th>值</th></tr><tr><td>a|b</td><td>1</td></tr></table>
        <pre>let x = 1
          indented</pre></body></html>
        """
        XCTAssertEqual(RichPaste.markdown(fromHTML: html), """
        ## 安装

        先运行 `npm i`，再看[文档](https://x.dev/docs)。**注意**：*别*跳过。

        - 一
          - 一点一
        - 二

        1. first
        2. second

        > 引用

        | 名称 | 值  |
        | ---- | --- |
        | a\\|b | 1   |

        ```
        let x = 1
          indented
        ```
        """)
    }

    func testPlainTextStaysPlain() {
        XCTAssertNil(RichPaste.markdown(fromHTML: "<p>just words</p>"))
        XCTAssertNil(RichPaste.markdown(fromHTML: #"<div style="white-space: pre;"><span style="color:#f00">let</span> <b>x</b></div>"#),
                     "an editor's code keeps its plain text")
        XCTAssertEqual(RichPaste.markdown(fromHTML: #"<p><span style="font-weight: bold">粗</span>和<br>换行</p>"#), "**粗**和\n换行")
    }
}

@MainActor
final class LinkCompletionTests: XCTestCase {
    func testContext() {
        func ctx(_ s: String) -> LinkCompletion.Context? {
            let ns = s as NSString
            return LinkCompletion.context(ns.replacingOccurrences(of: "^", with: "") as NSString, caret: ns.range(of: "^").location)?.0
        }
        XCTAssertEqual(ctx("see [spec](do^"), .path("do"))
        XCTAssertEqual(ctx("see [spec](^"), .path(""))
        XCTAssertEqual(ctx("[a](docs/x.md#ins^"), .heading(path: "docs/x.md", prefix: "ins"))
        XCTAssertEqual(ctx("[a](#^"), .heading(path: "", prefix: ""))
        XCTAssertEqual(ctx("```sw^"), .language("sw"))
        XCTAssertNil(ctx("[a](done) and ^"))
        XCTAssertNil(ctx("[a](two words^"))
    }

    func testPathsAndAnchors() {
        let folder = URL(fileURLWithPath: "/r/docs")
        let files = ["/r/docs/spec.md", "/r/README.md", "/r/docs/milestones/m1.md", "/r/src/special.swift"].map { URL(fileURLWithPath: $0) }
        XCTAssertEqual(LinkCompletion.paths("sp", files: files, folder: folder), ["spec.md", "../src/special.swift"])
        XCTAssertEqual(LinkCompletion.paths("../R", files: files, folder: folder), ["../README.md"])
        XCTAssertEqual(LinkCompletion.paths("m1", files: files, folder: folder), ["milestones/m1.md"])
        XCTAssertEqual(LinkCompletion.anchors("# Folio 编辑\n## 安装 `npm`\n## 安装 npm\n```\n# not\n```"),
                       ["folio-编辑", "安装-npm", "安装-npm-1"])
        XCTAssertEqual(LinkCompletion.languages("sw"), ["swift"])
    }
}

final class RevertChangeTests: XCTestCase {
    private func revert(_ old: String, _ new: String, at line: Int) -> String? {
        guard let c = RevertChange.change(from: old, to: new, at: line) else { return nil }
        let e = RevertChange.edit(c, in: new)
        return (new as NSString).replacingCharacters(in: e.range, with: e.replacement)
    }

    func testOnlyThatChangeGoesBack() {
        let old = "a\nb\nc\nd\ne\n"
        let new = "a\nB\nc\nd\nE\n"
        XCTAssertEqual(RevertChange.change(from: old, to: new, at: 1), .init(new: 1..<2, old: ["b"]))
        XCTAssertEqual(revert(old, new, at: 1), "a\nb\nc\nd\nE\n")
        XCTAssertEqual(revert(old, new, at: 4), "a\nB\nc\nd\ne\n")
        XCTAssertNil(revert(old, new, at: 2), "an unchanged line")
    }

    func testAddedAndRemovedLines() {
        XCTAssertEqual(revert("a\nc\n", "a\nb1\nb2\nc\n", at: 2), "a\nc\n")
        // Removed lines are marked on the line above them.
        XCTAssertEqual(revert("a\nb\nc\n", "a\nc\n", at: 0), "a\nb\nc\n")
        XCTAssertEqual(revert("a\nb", "a", at: 0), "a\nb")
        XCTAssertEqual(revert("a", "a\nz", at: 1), "a")
    }
}

@MainActor
final class LinkPreviewTests: XCTestCase {
    func testExcerpt() {
        let text = "---\ntitle: x\n---\n\n# Spec\n\nIntro\n\n<!-- kani #a1b2 open\n@ruru: hi\n-->\n\n## 安装\n\nRun it\n"
        XCTAssertEqual(LinkPreview.excerpt(text, fragment: nil), ["# Spec", "", "Intro", "", "", "## 安装", "", "Run it"])
        XCTAssertEqual(LinkPreview.excerpt(text, fragment: "安装"), ["## 安装", "", "Run it"])
        XCTAssertEqual(LinkPreview.excerpt(text, fragment: nil, limit: 2), ["# Spec"])
    }
}

@MainActor
final class FoldingTests: XCTestCase {
    func testWhatFolds() {
        let lines = "---\nt: 1\n---\n# A\ntext\n## B\n```\n# not a heading\n```\n\n# C\n<!-- kani #a1b2 open\n@x: y\n-->\nend".components(separatedBy: "\n")
        XCTAssertEqual(Folding.range(lines, at: 0), 1..<3)
        XCTAssertEqual(Folding.range(lines, at: 3), 4..<9, "up to the next H1, the code block's # isn't one, the blank line stays")
        XCTAssertEqual(Folding.range(lines, at: 5), 6..<9)
        XCTAssertEqual(Folding.range(lines, at: 6), 7..<9)
        XCTAssertNil(Folding.range(lines, at: 7))
        XCTAssertEqual(Folding.range(lines, at: 11), 12..<14)
        XCTAssertNil(Folding.range(lines, at: 4))
    }
}

@MainActor
final class FoldingEditorTests: XCTestCase {
    func testFoldHidesTheSectionAndOpensForTheCaret() throws {
        let editor = SourceEditor(text: "top\n# A\none\ntwo\n# B\nthree\n", markdown: true, fontSize: 15,
                                  folder: FileManager.default.temporaryDirectory, root: nil)
        editor.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        editor.layoutColumn()
        let before = try XCTUnwrap(editor.y(ofLine: 4))
        editor.toggleFold(1)
        XCTAssertTrue(editor.isHidden(2) && editor.isHidden(3))
        let after = try XCTUnwrap(editor.y(ofLine: 4))
        XCTAssertLessThan(after, before - editor.lineHeight, "the folded lines take no room")
        // Typing above the fold moves it with its lines.
        editor.textView.insertText("intro\n", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(editor.isFolded(2))
        // The caret going into the folded lines opens them.
        editor.textView.setSelectedRange(NSRange(location: ("intro\ntop\n# A\n" as NSString).length, length: 0))
        XCTAssertFalse(editor.isFolded(2))
    }
}
