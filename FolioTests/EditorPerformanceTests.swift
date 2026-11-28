import XCTest
@testable import Folio

/// docs/editing-spec.md §1.7: typing in a 1 MB Markdown file stays under a frame; 4 MB opens and edits.
@MainActor
final class EditorPerformanceTests: XCTestCase {
    private func document(bytes: Int) -> String {
        let block = """
        ## Section

        Paragraph with **bold**, `code`, a [link](docs/a.md) and a path docs/editing-spec.md, 中文混排的一段文字。

        - item one
        - item two with `inline`

        ```swift
        let value = try SafeWriter.save(text, format: format, to: url, baseHash: nil)
        ```


        """
        var text = "# Big\n\n"
        while text.utf8.count < bytes { text += block }
        return text
    }

    /// Main-thread time for one keystroke, the restyle after it included.
    private func keystroke(_ editor: SourceEditor, at location: Int) async -> Double {
        let start = CFAbsoluteTimeGetCurrent()
        editor.textView.setSelectedRange(NSRange(location: location, length: 0))
        editor.textView.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(1))
        return (CFAbsoluteTimeGetCurrent() - start) * 1000 - 1
    }

    private func measure(bytes: Int) async -> (open: Double, typing: Double) {
        let text = document(bytes: bytes)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        let start = CFAbsoluteTimeGetCurrent()
        let editor = SourceEditor(text: text, markdown: true, fontSize: 15, folder: FileManager.default.temporaryDirectory, root: nil)
        editor.scrollView.frame = window.contentView!.bounds
        window.contentView!.addSubview(editor.scrollView)
        editor.layoutColumn()
        editor.scrollView.layoutSubtreeIfNeeded()
        let open = (CFAbsoluteTimeGetCurrent() - start) * 1000
        var times: [Double] = []
        let middle = (text as NSString).length / 2
        for i in 0..<20 { times.append(await keystroke(editor, at: middle + i)) }
        times.sort()
        return (open, times[times.count / 2])
    }

    func testLargeFiles() async {
        let one = await measure(bytes: 1_000_000)
        let four = await measure(bytes: 4_000_000)
        print(String(format: "PERF 1MB open %.0f ms, keystroke median %.1f ms; 4MB open %.0f ms, keystroke median %.1f ms",
                     one.open, one.typing, four.open, four.typing))
        XCTAssertLessThan(one.typing, 16, "a keystroke in 1 MB")
        XCTAssertLessThan(four.open, 5000)
    }
}
