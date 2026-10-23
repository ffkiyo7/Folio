import Carbon.HIToolbox
import XCTest
@testable import Folio

@MainActor
final class ShortcutTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: "FolioTests.shortcuts")
        defaults.removePersistentDomain(forName: "FolioTests.shortcuts")
    }

    func testDisplayAndStorage() {
        XCTAssertEqual(Shortcut("t", [.command, .option]).display, "⌥⌘T")
        XCTAssertEqual(Shortcut("\u{F702}", [.command, .option]).display, "⌥⌘←")
        XCTAssertEqual(Shortcut("[", [.command, .shift]).display, "⇧⌘[")
        XCTAssertEqual(Shortcut("gg").display, "gg")
        let shortcut = Shortcut("p", [.command, .option])
        XCTAssertEqual(Shortcut(rawValue: shortcut.rawValue), shortcut)
        XCTAssertEqual(KeyCombo.default.shortcut, Shortcut(" ", .option))
    }

    func testStoreKeepsChangesAndRestoresDefaults() {
        let store = ShortcutStore(defaults: defaults)
        XCTAssertEqual(store.shortcut(for: .find), Shortcut("f", .command))
        store.set(Shortcut("l", [.command, .option]), for: .find)
        store.set(nil, for: .reload)
        XCTAssertTrue(store.isCustomized(.find))

        let reopened = ShortcutStore(defaults: defaults)
        XCTAssertEqual(reopened.shortcut(for: .find), Shortcut("l", [.command, .option]))
        XCTAssertNil(reopened.shortcut(for: .reload), "turned off")
        XCTAssertNil(reopened.keyboardShortcut(.reload))

        reopened.set(Shortcut("y"), for: .scrollDown)
        XCTAssertEqual(reopened.readingKeys["down"], "y")

        reopened.reset(.find)
        XCTAssertEqual(reopened.shortcut(for: .find), Shortcut("f", .command))
        XCTAssertFalse(reopened.isCustomized(.find))
        reopened.resetAll()
        XCTAssertEqual(ShortcutStore(defaults: defaults).assignments, ShortcutStore(defaults: UserDefaults(suiteName: "FolioTests.empty")!).assignments)
    }

    func testConflictsAreRefused() {
        let assignments = ShortcutStore(defaults: defaults).assignments
        func problem(_ shortcut: Shortcut, _ action: ShortcutAction) -> ShortcutProblem? {
            ShortcutStore.problem(with: shortcut, for: action, assignments: assignments, global: Shortcut(" ", .option))
        }
        XCTAssertNil(problem(Shortcut("l", [.command, .option]), .find))
        XCTAssertEqual(problem(Shortcut("p", .command), .find), .taken(.quickOpen))
        XCTAssertNil(problem(Shortcut("f", .command), .find), "its own shortcut again")
        XCTAssertEqual(problem(Shortcut("q", .command), .find), .reserved)
        XCTAssertEqual(problem(Shortcut("w", .command), .find), .reserved)
        XCTAssertNil(problem(Shortcut("w", .command), .closePane), "⌘W is the close command's own")
        XCTAssertEqual(problem(Shortcut("l"), .find), .needsModifier)
        XCTAssertEqual(problem(Shortcut(" ", .option), .find), .taken(.summonLauncher))
        // Reading keys: no ⌘, and no key that starts another.
        XCTAssertEqual(problem(Shortcut("j", .command), .scrollDown), .readingKeyOnly)
        XCTAssertNil(problem(Shortcut("n"), .scrollDown))
        XCTAssertEqual(problem(Shortcut("k"), .scrollDown), .taken(.scrollUp))
        XCTAssertEqual(problem(Shortcut("g"), .scrollDown), .taken(.top))
    }

    func testEventsBecomeShortcuts() throws {
        func key(_ chars: String, _ code: Int, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                           context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                           isARepeat: false, keyCode: UInt16(code)))
        }
        XCTAssertEqual(Shortcut(menuEvent: try key("t", kVK_ANSI_T, [.command, .option])), Shortcut("t", [.command, .option]))
        XCTAssertEqual(Shortcut(readingEvent: try key("G", kVK_ANSI_G, .shift)), Shortcut("G"))
        XCTAssertNil(Shortcut(readingEvent: try key("j", kVK_ANSI_J, .command)))
    }
}
