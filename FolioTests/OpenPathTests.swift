import XCTest
@testable import Folio

final class PathCompletionTests: XCTestCase {
    let folder = TempFolder()

    func testResolveAndComplete() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder.url.appendingPathComponent("docs/deep"), withIntermediateDirectories: true)
        try fm.createDirectory(at: folder.url.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        folder.write("docs/spec.md", "x")
        folder.write("docs/Specs.txt", "x")
        folder.write(".notes.md", "x")
        let root = folder.url

        XCTAssertEqual(PathCompletion.resolve("docs/spec.md", root: root), root.appendingPathComponent("docs/spec.md").standardizedFileURL)
        XCTAssertEqual(PathCompletion.resolve("~/x", root: nil)?.path, NSHomeDirectory() + "/x")
        XCTAssertEqual(PathCompletion.resolve("'\(root.path)/docs'", root: nil), root.appendingPathComponent("docs").standardizedFileURL,
                       "a pasted path in quotes")
        XCTAssertNil(PathCompletion.resolve("docs", root: nil))
        XCTAssertTrue(PathCompletion.looksLikePath(" ~/a"))
        XCTAssertFalse(PathCompletion.looksLikePath("spec"))

        XCTAssertEqual(PathCompletion.candidates("docs/sp", root: root).map(\.text), ["docs/spec.md", "docs/Specs.txt"])
        XCTAssertEqual(PathCompletion.candidates("docs/", root: root).map(\.text), ["docs/deep/", "docs/spec.md", "docs/Specs.txt"])
        XCTAssertEqual(PathCompletion.candidates("", root: root).map(\.text), ["docs/"], "dotfiles only once a dot is typed")
        XCTAssertEqual(PathCompletion.candidates(".", root: root).map(\.text), [".claude/", ".notes.md"])
        XCTAssertEqual(PathCompletion.candidates(root.path + "/do", root: nil).map(\.text), [root.path + "/docs/"])
    }
}

@MainActor
final class OpenPathTests: XCTestCase {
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

    func testRootFollowsAWorktreeInside() throws {
        try git("init", "-q")
        folder.write("README.md", "main")
        try git("add", "README.md")
        try git("commit", "-q", "-m", "First")
        try git("worktree", "add", "-q", "-b", "fix-ui", ".claude/worktrees/fix-ui")
        let inWorktree = folder.url.appendingPathComponent(".claude/worktrees/fix-ui/README.md")
        let worktree = try XCTUnwrap(Worktree.of(inWorktree))
        XCTAssertEqual(worktree.name, "worktrees/fix-ui")
        XCTAssertEqual(worktree.branch, "fix-ui")
        XCTAssertNil(Worktree.of(folder.url.appendingPathComponent("README.md")), "the main checkout isn't a linked worktree")

        let main = folder.url.standardizedFileURL
        XCTAssertEqual(ReaderModel.root(for: inWorktree, current: main), worktree.root)
        XCTAssertEqual(ReaderModel.root(for: folder.url.appendingPathComponent("README.md"), current: main), main)
        let docs = folder.url.appendingPathComponent("docs")
        XCTAssertEqual(ReaderModel.root(for: docs.appendingPathComponent("a.md"), current: docs), docs, "a folder window keeps its folder")
        XCTAssertEqual(RecentsMenu.label(inWorktree), "README.md — worktrees/fix-ui")
    }

    func testOpenDotfileIsListed() {
        let hidden = folder.write(".notes.md", "x")
        folder.write(".other.md", "y")
        folder.write("a.md", "z")
        let model = FolderModel(url: folder.url)
        XCTAssertEqual(model.files.map(\.name), ["a.md"])
        model.shownHidden = hidden
        XCTAssertEqual(Set(model.files.map(\.name)), ["a.md", ".notes.md"], "only the open one of the dotfiles")
    }

    /// 打开路径… on a file in a worktree under the window's repository: it opens, saves, and ⌘P searches that worktree.
    func testOpenPathIntoWorktreeAndEdit() async throws {
        try git("init", "-q")
        folder.write("README.md", "main")
        try git("add", "README.md")
        try git("commit", "-q", "-m", "First")
        try git("worktree", "add", "-q", "-b", "fix-ui", ".claude/worktrees/fix-ui")
        let wt = folder.url.appendingPathComponent(".claude/worktrees/fix-ui")
        try FileManager.default.createDirectory(at: wt.appendingPathComponent("docs"), withIntermediateDirectories: true)
        let target = wt.appendingPathComponent("docs/x.md")
        try "# X\n".write(to: target, atomically: true, encoding: .utf8)

        let controller = ReaderWindowController(model: ReaderModel(url: folder.url))
        controller.showWindow(nil)
        controllers.append(controller)
        let model = controller.model
        await waitUntil("loaded") { model.content == .text }

        model.showQuickOpen(.path)
        let quickOpen = try XCTUnwrap(model.quickOpen)
        quickOpen.query = ".claude/worktrees/fix-ui/docs/x.md"
        let row = try XCTUnwrap(quickOpen.results.files.first)
        XCTAssertNil(row.completion, "the path as typed comes first")
        model.pickQuickOpen(row)
        await waitUntil("opened") { model.fileURL == target.standardizedFileURL && model.content == .text }
        XCTAssertEqual(model.subtitlePlace, "worktrees/fix-ui · fix-ui")

        model.toggleSource()
        await waitUntil("editor") { model.focused.showsEditor }
        let view = try XCTUnwrap(model.focused.session).editor.textView
        view.setSelectedRange(NSRange(location: 4, length: 0))
        view.insertText("edited\n", replacementRange: NSRange(location: NSNotFound, length: 0))
        model.save()
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "# X\nedited\n")

        model.showQuickOpen()
        let search = try XCTUnwrap(model.quickOpen)
        XCTAssertEqual(search.root, wt.standardizedFileURL)
        await waitUntil("indexed") { search.files.contains { $0.relativePath == "docs/x.md" } }
    }
}
