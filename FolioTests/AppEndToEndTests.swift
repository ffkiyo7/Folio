import XCTest
@testable import Folio

/// App-level behavior through the real window manager: welcome window, settings, session, launcher, CLI.
@MainActor
final class AppEndToEndTests: XCTestCase {
    let folder = TempFolder()

    private static let prefKeys = [
        Prefs.Key.restoreSession, Prefs.Key.autoReload, Prefs.Key.afterReload, Prefs.Key.reloadNotice,
        Prefs.Key.linkTarget, Prefs.Key.bodyFont, Prefs.Key.fontSize, Prefs.Key.lineWidth, Prefs.Key.windowOpacity,
        Prefs.Key.documentAccent, Prefs.Key.autoCopy, AccentOption.storageKey
    ]
    private var savedPrefs: [String: Any] = [:]

    // The test host shares the app's defaults domain: each test starts from defaults and puts the
    // user's own settings back afterwards.
    override func setUp() async throws {
        // Only the app's own domain: object(forKey:) would also see global values and copy them in.
        let own = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier!) ?? [:]
        savedPrefs = [:]
        for key in Self.prefKeys {
            if let value = own[key] { savedPrefs[key] = value }
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() async throws {
        LauncherPanel.shared.cancel()
        closeReaderWindows()
        WelcomeWindowController.close()
        for key in Self.prefKeys { UserDefaults.standard.set(savedPrefs[key], forKey: key) }
    }

    private func set(_ key: String, _ value: Any) { UserDefaults.standard.set(value, forKey: key) }

    private func openWindow(_ url: URL) -> ReaderModel {
        WindowManager.shared.openInNewWindow(url)
        return readerModels.first { $0.fileURL == url || $0.folder?.url == url }!
    }

    private func js(_ model: ReaderModel, _ expr: String) async -> Any? { await model.web.evaluate(expr) }

    private func waitRendered(_ model: ReaderModel, _ check: String, timeout: TimeInterval = 8,
                              file: StaticString = #filePath, line: UInt = #line) async {
        await waitUntil(check, timeout: timeout, {
            model.content == .text ? (await self.js(model, check) as? Bool) == true : false
        }, file: file, line: line)
    }

    private func longMarkdown(_ count: Int = 200) -> [String] {
        (1...count).map { "Paragraph \($0) " + String(repeating: "text ", count: 30) }
    }

    private func closeReaderWindows() {
        for window in NSApp.windows where window.windowController is ReaderWindowController {
            window.close()
        }
    }

    private var readerModels: [ReaderModel] {
        NSApp.windows.filter(\.isVisible).compactMap { ($0.windowController as? ReaderWindowController)?.model }
    }

    // MARK: Welcome

    func testWelcomeClosesWhenAFileOpens() async {
        closeReaderWindows()
        WelcomeWindowController.show()
        XCTAssertEqual(WelcomeWindowController.current?.window?.isVisible, true)

        let url = folder.write("note.md", "# Note")
        WindowManager.shared.open([url])
        XCTAssertNil(WelcomeWindowController.current, "opening a file closes the welcome window")
        XCTAssertEqual(readerModels.map(\.fileURL), [url])
        XCTAssertEqual(Recents.files(limit: 1).first?.url, url)

        // A second open of the same file brings its window forward instead of opening another.
        WindowManager.shared.open([url])
        XCTAssertEqual(readerModels.count, 1)

        closeReaderWindows()
        XCTAssertEqual(WelcomeWindowController.current?.window?.isVisible, true,
                       "closing the last file goes back to the welcome window")
    }

    // MARK: Settings

    func testSettingsRestyleOpenWindows() async {
        set(Prefs.Key.fontSize, 18)
        set(Prefs.Key.bodyFont, "serif")
        set(Prefs.Key.lineWidth, "wide")
        set(AccentOption.storageKey, "orange")
        let model = openWindow(folder.write("a.md", "# A\n\n[link](https://example.com)"))
        await waitRendered(model, "getComputedStyle(document.body).fontSize === '18px'")
        let width = await js(model, "getComputedStyle(document.querySelector('.md')).maxWidth") as? String
        XCTAssertEqual(width, "900px")
        let accent = "getComputedStyle(document.documentElement).getPropertyValue('--accent').trim()"
        // The accents are the system colors (macOS 26 moved them), whatever their hex is today.
        await waitRendered(model, "\(accent) === '\(AccentOption.orange.hex)'")

        // Changing settings restyles the open window without a reload.
        set(Prefs.Key.fontSize, 14)
        await waitRendered(model, "getComputedStyle(document.body).fontSize === '14px'")
        set(Prefs.Key.documentAccent, "purple")
        model.updateDocumentAccent()
        await waitRendered(model, "\(accent) === '\(AccentOption.purple.hex)'")
        set(Prefs.Key.windowOpacity, 70.0)
        await waitUntil("translucent window") { model.window?.isOpaque == false }
        // The window paints the page color; the page's own sticky parts (line numbers) follow the opacity.
        await waitRendered(model, "getComputedStyle(document.documentElement).getPropertyValue('--page-alpha').trim() === '0.7'")
        let page = await js(model, "getComputedStyle(document.documentElement).backgroundColor") as? String
        XCTAssertEqual(page, "rgba(0, 0, 0, 0)")

        // 选中文字后自动拷贝: a mouse selection is copied at once.
        set(Prefs.Key.autoCopy, true)
        await waitUntil("copied on mouse up") {
            _ = await self.js(model, """
            (() => { const t = document.querySelector('.md h1').firstChild; const r = document.createRange();
              r.setStart(t, 0); r.setEnd(t, 1); const s = getSelection(); s.removeAllRanges(); s.addRange(r);
              document.querySelector('.md h1').dispatchEvent(new MouseEvent('mouseup', { bubbles: true })); return true })()
            """)
            return model.notice == .copied
        }
    }

    // MARK: Session restore

    func testSessionRestoresWindowsFilesAndScroll() async {
        let long = openWindow(folder.write("long.md", longMarkdown().joined(separator: "\n\n")))
        await waitRendered(long, "document.querySelectorAll('.md p').length === 200")
        let sub = folder.url.appendingPathComponent("empty", isDirectory: true)
        try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let empty = openWindow(sub)
        await waitUntil("folder window") { empty.content == .noFile }

        _ = await js(long, "(window.scrollTo(0, 5000), true)")
        await waitUntil("anchor reported") { (long.anchor?.line ?? 0) > 0 }
        let line = long.anchor!.line
        let frame = long.window!.frame
        // A second pane on the right, with the first pane focused and wider.
        long.openInNewPane(folder.write("side.md", "# Side"))
        long.widths = [0.6, 0.4]
        long.focus(long.panes[0])
        Session.save()
        XCTAssertEqual(Session.load().count, 2)

        closeReaderWindows()
        XCTAssertTrue(Session.restore())
        XCTAssertEqual(Set(readerModels.map { $0.fileURL?.lastPathComponent ?? $0.folder!.name }), ["long.md", "empty"])
        let restored = readerModels.first { $0.fileURL?.lastPathComponent == "long.md" }!
        XCTAssertEqual(restored.window?.frame, frame)
        XCTAssertEqual(restored.panes.map { $0.fileURL?.lastPathComponent }, ["long.md", "side.md"])
        XCTAssertEqual(restored.focusedIndex, 0)
        XCTAssertEqual(restored.widths, [0.6, 0.4])
        await waitRendered(restored, "document.querySelectorAll('.md p').length === 200")
        let scrolled = await js(restored, "window.scrollY") as? Double ?? 0
        XCTAssertGreaterThan(scrolled, 3000)
        // Restoring scrolls, so the page reports the same first visible line again.
        await waitUntil("reading position is back") { restored.anchor?.line == line }
    }

    func testSessionSkipsMissingFiles() {
        let kept = folder.write("kept.md", "x")
        let gone = folder.url.appendingPathComponent("gone.md")
        Session.save([
            Session.Entry(folder: folder.url, file: gone, anchor: nil, frame: nil),
            Session.Entry(folder: folder.url, file: kept, anchor: nil, frame: nil),
            Session.Entry(folder: folder.url.appendingPathComponent("nowhere"), file: nil, anchor: nil, frame: nil)
        ])
        closeReaderWindows()
        XCTAssertTrue(Session.restore())
        // The missing file falls back to its folder, which opens its newest file; the missing folder is skipped.
        XCTAssertEqual(readerModels.count, 2)
        XCTAssertTrue(readerModels.allSatisfy { $0.folder?.url.path == folder.url.path })
    }

    // MARK: Global shortcut panel

    func testLauncherReopensLastFileOfFolder() async throws {
        let projects = folder.url.appendingPathComponent("LauncherProject", isDirectory: true)
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        let readme = folder.write("LauncherProject/README.md", "# Readme")
        let notes = folder.write("LauncherProject/notes.md", "# Notes")
        let model = openWindow(readme)
        model.open(notes) // the last file read in the folder
        closeReaderWindows()

        let panel = LauncherPanel.shared
        panel.show()
        XCTAssertTrue(panel.isVisible)
        let launcher = panel.launcher
        XCTAssertEqual(launcher.folders.first?.url.lastPathComponent, "LauncherProject")

        launcher.query = "launcherproj"
        XCTAssertEqual(launcher.filtered.map(\.url.lastPathComponent), ["LauncherProject"])
        panel.pick(launcher.filtered[0])
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(readerModels.map(\.fileURL), [notes])
    }

    // MARK: Command line

    private func run(_ executable: URL, _ args: [String], in cwd: URL) throws -> (status: Int32, stderr: String) {
        let process = Process()
        process.executableURL = executable
        process.arguments = args
        process.currentDirectoryURL = cwd
        let err = Pipe()
        process.standardError = err
        try process.run()
        process.waitUntilExit()
        let text = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (process.terminationStatus, text)
    }

    func testCommandLineToolOpensFolderAndFile() async throws {
        // `open` hands the paths to a running copy of this app; with a second copy open (the developer's),
        // they would go there instead of to the test host.
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier!)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        try XCTSkipIf(!others.isEmpty, "another copy of Folio is running")
        let bin = folder.url.appendingPathComponent("bin", isDirectory: true)
        let link = bin.appendingPathComponent("folio")
        let tool = CommandLineTool()
        XCTAssertTrue(tool.install(link: link), tool.lastError ?? "")
        XCTAssertTrue(CommandLineTool.points(link, to: CommandLineTool.script))

        let project = folder.url.appendingPathComponent("CLIProject", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let readme = folder.write("CLIProject/README.md", "# From the shell")
        closeReaderWindows()

        // `folio .` from inside the folder: the running app gets the folder and opens its newest file.
        XCTAssertEqual(try run(link, ["."], in: project).status, 0)
        await waitUntil("folder window", timeout: 8) { self.readerModels.contains { $0.folder?.url.path == project.path } }
        XCTAssertEqual(readerModels.first?.fileURL, readme)

        let missing = try run(link, ["nope.md"], in: project)
        XCTAssertEqual(missing.status, 1)
        XCTAssertTrue(missing.stderr.contains("No such file"))
    }
}
