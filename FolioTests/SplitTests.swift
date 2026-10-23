import XCTest
@testable import Folio

final class PaneLayoutTests: XCTestCase {
    func testDropZones() {
        // One pane 1000 pt wide: the right half opens a new pane after it, the left quarter one before it, the
        // quarter between replaces.
        XCTAssertEqual(PaneLayout.zone(at: 100, widths: [1], total: 1000), .insert(0))
        XCTAssertEqual(PaneLayout.zone(at: 400, widths: [1], total: 1000), .replace(0))
        XCTAssertEqual(PaneLayout.zone(at: 500, widths: [1], total: 1000), .insert(1))
        // Two panes: the right half of the left pane inserts between them.
        XCTAssertEqual(PaneLayout.zone(at: 500, widths: [0.5, 0.5], total: 1300), .insert(1))
        XCTAssertEqual(PaneLayout.zone(at: 900, widths: [0.5, 0.5], total: 1300), .replace(1))
        XCTAssertEqual(PaneLayout.zone(at: 1000, widths: [0.5, 0.5], total: 1300), .insert(2))
        // No room for another 320 pt pane, or four panes already: only replace.
        XCTAssertEqual(PaneLayout.zone(at: 50, widths: [0.5, 0.5], total: 900), .replace(0))
        XCTAssertEqual(PaneLayout.zone(at: 10, widths: PaneLayout.equal(4), total: 4000), .replace(0))
        XCTAssertFalse(PaneLayout.canSplit(count: 4, total: 4000))
        XCTAssertTrue(PaneLayout.canSplit(count: 1, total: 640))
    }

    func testSideColumnsFoldAsTheWindowNarrows() {
        func columns(_ width: Double, sidebar: Double? = 240, inspector: Double? = 300) -> PaneLayout.Columns {
            PaneLayout.columns(width: width, reading: 400, sidebar: sidebar, inspector: inspector)
        }
        XCTAssertEqual(columns(940), .init(sidebar: true, inspector: true))
        // The right column goes first, then the sidebar; the reading area keeps its minimum.
        XCTAssertEqual(columns(939), .init(sidebar: true, inspector: false))
        XCTAssertEqual(columns(639), .init(sidebar: false, inspector: false))
        // A column the user hid leaves its room to the other.
        XCTAssertEqual(columns(700, sidebar: nil), .init(sidebar: false, inspector: true))
        // A right column narrower than the sidebar still goes first.
        XCTAssertEqual(columns(700, sidebar: 420, inspector: 240), .init(sidebar: false, inspector: false))
        XCTAssertEqual(PaneLayout.minReadingWidth(panes: 1), 400)
        XCTAssertEqual(PaneLayout.minReadingWidth(panes: 3), 960)
    }

    func testWidths() {
        XCTAssertEqual(PaneLayout.equal(4), [0.25, 0.25, 0.25, 0.25])
        XCTAssertEqual(PaneLayout.removing([0.5, 0.25, 0.25], at: 0), [0.5, 0.5])
        XCTAssertEqual(PaneLayout.normalized([2, 0]), [0.5, 0.5], "a zero width is not kept")
        // Dragging a divider moves width between its two panes only, and stops at the minimum width.
        let moved = PaneLayout.resize([0.5, 0.5], divider: 0, by: 100, total: 1000)
        XCTAssertEqual(moved[0], 0.6, accuracy: 1e-9)
        XCTAssertEqual(moved[1], 0.4, accuracy: 1e-9)
        let clamped = PaneLayout.resize([0.4, 0.3, 0.3], divider: 1, by: 1000, total: 2000)
        XCTAssertEqual(clamped[0], 0.4, accuracy: 1e-9)
        XCTAssertEqual(clamped[1], 0.44, accuracy: 1e-9)
        XCTAssertEqual(clamped[2], 0.16, accuracy: 1e-9)
        let frames = PaneLayout.frames([0.25, 0.75], total: 800)
        XCTAssertEqual(frames.map(\.upperBound), [200, 800])
    }
}
