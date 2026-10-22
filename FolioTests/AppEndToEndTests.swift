import UniformTypeIdentifiers
import XCTest
@testable import Folio

/// App-level behavior through the real window manager: welcome window, settings, session, launcher, CLI.
@MainActor
final class AppEndToEndTests: XCTestCase {
    let folder = TempFolder()

    override func tearDown() async throws {
        closeReaderWindows()
        WelcomeWindowController.close()
    }

    private func closeReaderWindows() {
        for window in NSApp.windows where window.windowController is ReaderWindowController {
            window.close()
        }
    }

    private var readerModels: [ReaderModel] {
        NSApp.windows.compactMap { ($0.windowController as? ReaderWindowController)?.model }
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
    }
}
