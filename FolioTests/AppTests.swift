import Carbon.HIToolbox
import UniformTypeIdentifiers
import XCTest
@testable import Folio

@MainActor
final class AppTests: XCTestCase {
    func testFileFamilies() {
        XCTAssertTrue(FileFamily.markdown.types.contains(UTType(filenameExtension: "md")!))
        XCTAssertTrue(FileFamily.text.types.contains(.plainText))
        XCTAssertTrue(FileFamily.code.types.contains(.json))
        XCTAssertFalse(FileFamily.code.types.contains { $0.isDynamic })
    }

    func testFirstChangedLine() {
        XCTAssertNil(ReaderModel.firstChangedLine("a\nb", "a\nb"))
        XCTAssertEqual(ReaderModel.firstChangedLine("a\nb\nc", "a\nB\nc"), 1)
        XCTAssertEqual(ReaderModel.firstChangedLine("a\nb", "a\nb\nc"), 2)
    }

    func testKeyCombo() {
        let combo = KeyCombo(keyCode: 111, modifiers: UInt32(controlKey | optionKey | shiftKey), key: "F12")
        XCTAssertEqual(KeyCombo(combo.rawValue), combo)
        XCTAssertEqual(KeyCombo.default.display, "⌥ Space")
    }
}
