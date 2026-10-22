import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import Folio

/// App-level behavior through the real window manager: welcome window, settings, session, launcher, CLI.
@MainActor
final class AppEndToEndTests: XCTestCase {
    let folder = TempFolder()

    private static let prefKeys = [
        Prefs.Key.restoreSession, Prefs.Key.autoReload, Prefs.Key.afterReload, Prefs.Key.reloadNotice,
        Prefs.Key.linkTarget, Prefs.Key.bodyFont, Prefs.Key.fontSize, Prefs.Key.lineWidth, Prefs.Key.windowOpacity,
        Prefs.Key.documentAccent, AccentOption.storageKey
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
    }

    func testFileFamilies() {
        let md = UTType(filenameExtension: "md")!
        XCTAssertTrue(FileFamily.markdown.types.contains(md))
        XCTAssertTrue(FileFamily.text.types.contains(.plainText))
        XCTAssertTrue(FileFamily.code.types.contains(.json))
        XCTAssertTrue(FileFamily.code.types.contains(UTType(filenameExtension: "swift")!))
        XCTAssertFalse(FileFamily.code.types.contains { $0.isDynamic })
        // Setting defaults goes through the Launch Services call that does not ask once per type.
        XCTAssertNotNil(DefaultApps.setHandler)
    }

    // MARK: Settings

    func testBodyTextSettings() async {
        set(Prefs.Key.fontSize, 18)
        set(Prefs.Key.bodyFont, "serif")
        set(Prefs.Key.lineWidth, "wide")
        let model = openWindow(folder.write("a.md", "# A\n\ntext"))
        await waitRendered(model, "getComputedStyle(document.body).fontSize === '18px'")
        let width = await js(model, "getComputedStyle(document.querySelector('.md')).maxWidth") as? String
        XCTAssertEqual(width, "900px")
        let family = await js(model, "getComputedStyle(document.querySelector('.md')).fontFamily") as? String
        XCTAssertTrue(family?.contains("serif") == true)

        // Changing a setting restyles open windows without a reload.
        set(Prefs.Key.fontSize, 14)
        set(Prefs.Key.lineWidth, "narrow")
        await waitRendered(model, "getComputedStyle(document.body).fontSize === '14px'")
        await waitRendered(model, "getComputedStyle(document.querySelector('.md')).maxWidth === '620px'")
    }

    func testAfterReloadFollowsToEnd() async {
        set(Prefs.Key.afterReload, "end")
        let paragraphs = longMarkdown()
        let model = openWindow(folder.write("long.md", paragraphs.joined(separator: "\n\n")))
        await waitRendered(model, "document.querySelectorAll('.md p').length === 200")
        folder.replaceAtomically("long.md", (paragraphs + ["The end"]).joined(separator: "\n\n"))
        await waitRendered(model, "document.querySelectorAll('.md p').length === 201")
        await waitRendered(model, "window.scrollY + innerHeight >= document.documentElement.scrollHeight - 8")
    }

    func testAfterReloadJumpsToChange() async {
        set(Prefs.Key.afterReload, "jump")
        var paragraphs = longMarkdown()
        let model = openWindow(folder.write("long.md", paragraphs.joined(separator: "\n\n")))
        await waitRendered(model, "document.querySelectorAll('.md p').length === 200")
        paragraphs[149] = "Changed paragraph"
        folder.replaceAtomically("long.md", paragraphs.joined(separator: "\n\n"))
        await waitRendered(model, "document.body.innerText.includes('Changed paragraph')")
        let top = await js(model, """
        (() => { const p = [...document.querySelectorAll('.md p')].find(e => e.textContent === 'Changed paragraph');
          const r = p.getBoundingClientRect(); return r.top >= 0 && r.bottom <= innerHeight })()
        """) as? Bool
        XCTAssertEqual(top, true, "the changed paragraph is in view")
    }

    func testAutoReloadOffWaitsForReload() async {
        set(Prefs.Key.autoReload, false)
        set(Prefs.Key.reloadNotice, false)
        let model = openWindow(folder.write("n.md", "before"))
        await waitRendered(model, "document.body.innerText.includes('before')")
        folder.replaceAtomically("n.md", "after")
        try? await Task.sleep(for: .seconds(1))
        let stale = await js(model, "document.body.innerText.includes('before')") as? Bool
        XCTAssertEqual(stale, true, "no automatic refresh")

        model.reload()
        await waitRendered(model, "document.body.innerText.includes('after')")
        XCTAssertEqual(model.notice, .path, "no notice when it is turned off")
    }

    func testLinksOpenInNewWindowSetting() async {
        set(Prefs.Key.linkTarget, "newWindow")
        folder.write("other.md", "# Other")
        let model = openWindow(folder.write("index.md", "[go](other.md)"))
        await waitRendered(model, "document.querySelector('.md a') !== null")
        _ = await js(model, "(document.querySelector('.md a').click(), true)")
        await waitUntil("second window") { self.readerModels.count == 2 }
        XCTAssertEqual(model.fileURL?.lastPathComponent, "index.md")
        XCTAssertTrue(readerModels.contains { $0.fileURL?.lastPathComponent == "other.md" })
    }

    func testFirstChangedLine() {
        XCTAssertNil(ReaderModel.firstChangedLine("a\nb", "a\nb"))
        XCTAssertEqual(ReaderModel.firstChangedLine("a\nb\nc", "a\nB\nc"), 1)
        XCTAssertEqual(ReaderModel.firstChangedLine("a\nb", "a\nb\nc"), 2)
        XCTAssertEqual(ReaderModel.firstChangedLine("a\nb\nc", "a"), 0)
    }

    func testAccentSettings() async {
        set(AccentOption.storageKey, "orange")
        let model = openWindow(folder.write("a.md", "[link](https://example.com)"))
        let accent = "getComputedStyle(document.documentElement).getPropertyValue('--accent').trim()"
        await waitRendered(model, "\(accent) === '#FF9500'")

        // The document accent can differ from the app's; "follow" goes back to the app's.
        set(Prefs.Key.documentAccent, "purple")
        model.updateDocumentAccent()
        await waitRendered(model, "\(accent) === '#AF52DE'")
        set(Prefs.Key.documentAccent, "")
        set(AccentOption.storageKey, "blue")
        model.updateDocumentAccent()
        await waitRendered(model, "\(accent) === '#007AFF'")

        // The accent never reaches system UI (open panels, menus): launch removes the AppleAccentColor
        // override an earlier build wrote, and changing the accent does not write it again.
        AccentOption.removeSystemOverride()
        set(AccentOption.storageKey, "purple")
        model.updateDocumentAccent()
        XCTAssertNil(UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier!)?["AppleAccentColor"])
    }

    func testDocumentAccentMenuShowsEachColor() throws {
        // Menu item dots are plain images in their own color, not templates the menu would paint in the app tint.
        set(AccentOption.storageKey, "purple")
        for option in [AccentOption.blue, .pink, .green] {
            let image = option.swatch
            XCTAssertFalse(image.isTemplate)
            let bitmap = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil).map(NSBitmapImageRep.init))
            let center = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2))
            let want = try XCTUnwrap(option.nsColor.usingColorSpace(bitmap.colorSpace))
            XCTAssertEqual(center.redComponent, want.redComponent, accuracy: 0.03, option.rawValue)
            XCTAssertEqual(center.greenComponent, want.greenComponent, accuracy: 0.03, option.rawValue)
            XCTAssertEqual(center.blueComponent, want.blueComponent, accuracy: 0.03, option.rawValue)
        }
    }

    func testSettingsTabsShareOneSize() {
        func naturalHeight(_ view: some View) -> CGFloat {
            let host = NSHostingView(rootView: view.fixedSize(horizontal: false, vertical: true).frame(width: SettingsView.size.width))
            return host.fittingSize.height
        }
        // 外观 fits without scrolling; 通用 is longer and scrolls inside the same size.
        let appearance = naturalHeight(AppearanceSettings())
        XCTAssertLessThanOrEqual(appearance, SettingsView.size.height)
        XCTAssertGreaterThan(appearance, SettingsView.size.height - 40, "the window is not much taller than 外观")
        XCTAssertGreaterThan(naturalHeight(GeneralSettings()), SettingsView.size.height)
    }

    func testSidebarIsFlushAndToggles() async {
        let model = openWindow(folder.write("a.md", "# A\n\n## B\n\ntext"))
        await waitRendered(model, "document.querySelector('.md') !== null")
        // No toolbar or split view: the sidebar is a flush, full-height panel and the header is in the title bar.
        XCTAssertNil(model.window?.toolbar)
        XCTAssertTrue(model.sidebarVisible)
        let full = model.web.view.frame.width
        model.toggleSidebar()
        XCTAssertFalse(model.sidebarVisible)
        await waitUntil("page takes the sidebar's width") { model.web.view.frame.width > full + 150 }
        model.toggleFolderSearch()
        XCTAssertTrue(model.sidebarVisible, "folder search brings the sidebar back")
    }

    func testWindowOpacity() async {
        let model = openWindow(folder.write("a.md", "text"))
        await waitRendered(model, "document.querySelector('.md') !== null")
        XCTAssertEqual(model.window?.isOpaque, true, "an opaque window keeps painting its background")
        XCTAssertNotEqual(model.window?.backgroundColor, .clear)

        set(Prefs.Key.windowOpacity, 70.0)
        await waitUntil("translucent window") { model.window?.isOpaque == false }
        XCTAssertEqual(model.window?.backgroundColor, .clear)
        await waitRendered(model, "getComputedStyle(document.documentElement).backgroundColor.endsWith(', 0.7)')")

        set(Prefs.Key.windowOpacity, 100.0)
        await waitUntil("opaque again") { model.window?.isOpaque == true }
        await waitRendered(model, "!getComputedStyle(document.documentElement).backgroundColor.startsWith('rgba')")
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
        Session.save()
        XCTAssertEqual(Session.load().count, 2)

        closeReaderWindows()
        XCTAssertTrue(Session.restore())
        XCTAssertEqual(Set(readerModels.map { $0.fileURL?.lastPathComponent ?? $0.folder!.name }), ["long.md", "empty"])
        let restored = readerModels.first { $0.fileURL?.lastPathComponent == "long.md" }!
        XCTAssertEqual(restored.window?.frame, frame)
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
        XCTAssertFalse(panel.styleMask.contains(.titled), "no window rim around the glass")
        let launcher = panel.launcher
        XCTAssertEqual(launcher.folders.first?.url.lastPathComponent, "LauncherProject")

        launcher.query = "launcherproj"
        XCTAssertEqual(launcher.filtered.map(\.url.lastPathComponent), ["LauncherProject"])
        launcher.query = "no such folder"
        XCTAssertTrue(launcher.filtered.isEmpty)

        launcher.query = ""
        panel.pick(launcher.filtered[0])
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(readerModels.map(\.fileURL), [notes])
    }

    func testHotKeyRegistration() {
        let combo = KeyCombo(keyCode: 111, modifiers: UInt32(controlKey | optionKey | shiftKey), key: "F12")
        XCTAssertEqual(KeyCombo(combo.rawValue), combo)
        XCTAssertEqual(KeyCombo.default.display, "⌥ Space")
        XCTAssertTrue(HotKey.shared.register(combo))
        XCTAssertTrue(HotKey.shared.register(nil))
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

        // `folio README.md` brings the window that already shows it forward.
        XCTAssertEqual(try run(link, ["README.md"], in: project).status, 0)
        try? await Task.sleep(for: .seconds(1))
        XCTAssertEqual(readerModels.count, 1)

        let missing = try run(link, ["nope.md"], in: project)
        XCTAssertEqual(missing.status, 1)
        XCTAssertTrue(missing.stderr.contains("No such file"))
    }
}
