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

    func testPageMessages() {
        // As WebKit hands them over: dictionaries of JSON-like values.
        XCTAssertEqual(PageMessage(body: ["type": "ready"]), .ready)
        XCTAssertEqual(PageMessage(body: ["type": "outline", "items": [["id": "a", "level": 2, "text": "安装"]]]),
                       .outline([OutlineItem(id: "a", level: 2, text: "安装")]))
        XCTAssertEqual(PageMessage(body: ["type": "heading", "id": NSNull()]), .heading(nil))
        XCTAssertEqual(PageMessage(body: ["type": "anchor", "line": 12, "delta": -3.5]),
                       .anchor(ReaderModel.Anchor(line: 12, delta: -3.5)))
        XCTAssertEqual(PageMessage(body: ["type": "link", "href": "file:///a.md", "newWindow": true]),
                       .link(href: "file:///a.md", newWindow: true))
        XCTAssertEqual(PageMessage(body: ["type": "context", "href": NSNull(), "rawHref": NSNull(), "text": "选中"]),
                       .context(WebBridge.ContextInfo(href: nil, rawHref: nil, text: "选中")))
        XCTAssertEqual(PageMessage(body: ["type": "metrics", "top": 120, "height": 3000.5, "view": 800]),
                       .metrics(ScrollMetrics(top: 120, height: 3000.5, view: 800)))
        XCTAssertNil(PageMessage(body: ["type": "unknown"]))
        XCTAssertNil(PageMessage(body: ["type": "anchor"]), "a required field is missing")
        XCTAssertNil(PageMessage(body: "ready"))
    }

    func testInspectorLayout() {
        // A saved order keeps its sections; ones it lacks (added in a later version) go last; unknown ones are dropped.
        XCTAssertEqual(InspectorSection.order(from: nil), [.search, .comments, .notes, .timeline])
        XCTAssertEqual(InspectorSection.order(from: "timeline,old,search,timeline"), [.timeline, .search, .comments, .notes])
        XCTAssertEqual(InspectorSection.moving(.search, to: 2, in: [.search, .notes, .timeline]), [.notes, .timeline, .search])
        XCTAssertEqual(InspectorSection.moving(.timeline, to: -1, in: [.search, .notes, .timeline]), [.timeline, .search, .notes])
    }

    func testOutlineFolding() {
        let items = [("a", 1), ("b", 2), ("c", 3), ("d", 2), ("e", 1)].map { OutlineItem(id: $0.0, level: $0.1, text: $0.0) }
        XCTAssertEqual(OutlineFolding.parents(items), ["a", "b"])
        // A folded heading hides the deeper ones after it, up to the next at its level or above.
        XCTAssertEqual(OutlineFolding.visible(items, folded: ["b"]).map(\.id), ["a", "b", "d", "e"])
        XCTAssertEqual(OutlineFolding.visible(items, folded: ["a", "b"]).map(\.id), ["a", "e"])
        // The current heading, hidden under a folded one, shows as that one.
        XCTAssertEqual(OutlineFolding.shown(for: "c", in: items, folded: ["a"]), "a")
        XCTAssertEqual(OutlineFolding.shown(for: "e", in: items, folded: ["a"]), "e")
        XCTAssertEqual(OutlineFolding.shown(for: "c", in: items, folded: []), "c")
    }

    func testKeyCombo() {
        let combo = KeyCombo(keyCode: 111, modifiers: UInt32(controlKey | optionKey | shiftKey), key: "F12")
        XCTAssertEqual(KeyCombo(combo.rawValue), combo)
        XCTAssertEqual(KeyCombo.default.display, "⌥ Space")
    }
}
