#if os(macOS)
import XCTest
import AppKit
@testable import BAB_Online

/// Cmd-= is View > Larger Table too (App/TableSizeKeys+macOS.swift): the menu item's "+" is
/// matched by AppKit only to the typed "+" (Shift-Cmd-= on a US layout).
@MainActor
final class TableSizeKeysTests: XCTestCase {
    private func key(_ chars: String, _ flags: NSEvent.ModifierFlags, code: UInt16 = 24) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                         context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false,
                         keyCode: code)!
    }

    func testOnlyAPlainCommandEqualsIsTheAlias() {
        XCTAssertTrue(TableSizeKeys.isLargerAlias(characters: "=", flags: .command))
        XCTAssertTrue(TableSizeKeys.isLargerAlias(characters: "=", flags: [.command, .capsLock]))
        XCTAssertFalse(TableSizeKeys.isLargerAlias(characters: "=", flags: []), "a bare = is text")
        XCTAssertFalse(TableSizeKeys.isLargerAlias(characters: "+", flags: [.command, .shift]), "the menu's own key")
        XCTAssertFalse(TableSizeKeys.isLargerAlias(characters: "=", flags: [.command, .option]))
        XCTAssertFalse(TableSizeKeys.isLargerAlias(characters: "-", flags: .command))
    }

    func testCommandEqualsStepsUpOnlyWhenLargerCanChangeSomething() throws {
        let suite = "TableSizeKeysTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = TableZoomCeilingStore(defaults: defaults)
        XCTAssertFalse(TableSizeKeys.handle(key("=", .command), store: store), "automatic is already the largest: the key goes on")
        store.set(TableZoomCeiling(1.1))
        XCTAssertTrue(TableSizeKeys.handle(key("=", .command), store: store))
        XCTAssertEqual(store.ceiling.value ?? 0, 1.15, accuracy: 1e-9)
        XCTAssertFalse(TableSizeKeys.handle(key("=", []), store: store))
        XCTAssertEqual(store.ceiling.value ?? 0, 1.15, accuracy: 1e-9)
    }
}
#endif
