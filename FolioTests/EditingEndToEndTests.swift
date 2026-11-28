import XCTest
@testable import Folio

/// Editing in a real reading window: the buffer, saving through the watcher, and changes on disk meanwhile.
@MainActor
final class EditingEndToEndTests: XCTestCase {
    let folder = TempFolder()
    private var controllers: [ReaderWindowController] = []

    override func tearDown() async throws {
        for c in controllers {
            c.model.discardAll()
            c.close()
        }
        controllers = []
        WelcomeWindowController.close()
    }

    private func editing(_ url: URL) async -> (ReaderModel, EditSession) {
        let controller = ReaderWindowController(model: ReaderModel(url: url))
        controller.showWindow(nil)
        controllers.append(controller)
        let model = controller.model
        await waitUntil("loaded") { model.content == .text }
        model.toggleSource()
        await waitUntil("editor") { model.focused.showsEditor }
        return (model, model.focused.session!)
    }

    private func type(_ text: String, at location: Int, in session: EditSession) {
        let view = session.editor.textView
        view.setSelectedRange(NSRange(location: location, length: 0))
        view.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    private func disk(_ name: String) -> String {
        (try? String(contentsOf: folder.url.appendingPathComponent(name), encoding: .utf8)) ?? ""
    }

    func testEditAndSave() async throws {
        let url = folder.write("note.md", "# Note\r\n\r\nFirst line\r\n")
        let (model, session) = await editing(url)
        type("Hello ", at: ("# Note\n\n" as NSString).length, in: session)
        XCTAssertTrue(model.isDirty)

        model.save()
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(disk("note.md"), "# Note\r\n\r\nHello First line\r\n", "line breaks as the file had them")
        XCTAssertEqual(model.notice, .saved)
        // The watcher's echo of our own write isn't a change from outside.
        try await Task.sleep(for: .seconds(1))
        XCTAssertNotEqual(model.notice, .updated)
        XCTAssertEqual(session.text, "# Note\n\nHello First line\n")
    }

    func testCleanBufferTakesChangeOnDiskAndUndoes() async {
        let url = folder.write("log.md", "one\ntwo\n")
        let (_, session) = await editing(url)
        folder.replaceAtomically("log.md", "one\ntwo\nthree from agent\n")
        await waitUntil("buffer updated") { session.text == "one\ntwo\nthree from agent\n" }
        XCTAssertFalse(session.isDirty)

        session.editor.textView.undoManager?.undo()
        XCTAssertEqual(session.text, "one\ntwo\n")
        // The buffer now differs from the disk.
        await waitUntil("dirty after undo") { session.isDirty }
    }

    func testSameLineConflictDoesNotWrite() async {
        let url = folder.write("plan.md", "alpha\nbeta\n")
        let (model, session) = await editing(url)
        type("mine ", at: 0, in: session)
        folder.replaceAtomically("plan.md", "theirs alpha\nbeta\n")
        await waitUntil("conflict") { session.banner == .conflict }

        model.save()
        XCTAssertEqual(disk("plan.md"), "theirs alpha\nbeta\n")
        XCTAssertTrue(session.isDirty)
        XCTAssertEqual(session.text, "mine alpha\nbeta\n")
    }
}
