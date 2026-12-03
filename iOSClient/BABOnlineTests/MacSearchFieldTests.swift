#if os(macOS)
import XCTest
import AppKit
import SwiftUI
@testable import BAB_Online

/// MacSearchField (the Players sheet's search on the Mac): its one button for accessibility is
/// the clear button (the test's `field.buttons.firstMatch`), typing follows the binding, Return
/// submits, and the clear button empties the binding without submitting.
@MainActor
final class MacSearchFieldTests: XCTestCase {
    private final class Box { var text = ""; var submits = 0 }

    private func make(_ box: Box) -> (MacSearchField.ClearOnlySearchField, MacSearchField.Coordinator) {
        let view = MacSearchField(text: Binding(get: { box.text }, set: { box.text = $0 }),
                                  prompt: "Type a username...", identifier: "players.search") { box.submits += 1 }
        let coordinator = view.makeCoordinator()
        let field = MacSearchField.ClearOnlySearchField()
        field.delegate = coordinator
        return (field, coordinator)
    }

    /// The glass has no room, so the field's first button cannot be clicked and the clear button
    /// is the one that can; the text takes the glass's room.
    func testTheGlassHasNoRoom() throws {
        let (field, _) = make(Box())
        let cell = try XCTUnwrap(field.cell as? MacSearchField.ClearOnlyCell)
        let bounds = NSRect(x: 0, y: 0, width: 240, height: 24)
        XCTAssertEqual(cell.searchButtonRect(forBounds: bounds), .zero)
        XCTAssertLessThan(cell.searchTextRect(forBounds: bounds).minX, NSSearchFieldCell().searchTextRect(forBounds: bounds).minX)
    }

    func testTypingReturnAndClear() {
        let box = Box()
        let (field, coordinator) = make(box)
        field.stringValue = "zz"
        coordinator.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual(box.text, "zz")
        XCTAssertEqual(box.submits, 0, "typing never submits")
        coordinator.searched(field)
        XCTAssertEqual(box.submits, 1, "Return submits")
        field.stringValue = ""
        coordinator.searched(field)
        XCTAssertEqual(box.text, "", "the clear button empties the binding")
        XCTAssertEqual(box.submits, 1, "and does not submit")
    }
}
#endif
