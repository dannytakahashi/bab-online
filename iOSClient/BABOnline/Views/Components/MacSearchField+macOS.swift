#if os(macOS)
import AppKit
import SwiftUI

/// The Players sheet's search field on the Mac: an NSSearchField over the list with no
/// magnifying glass, so its one clickable button is the clear button, as on iOS. `.searchable`
/// there puts a system search field in the sheet's title row whose first button is the glass
/// ("Search", which sends the search again), so the field's first button did not clear it
/// (`PlayersSearchUITests.testNothingFoundThenClearedShowsTheOnlineListAgain`, seen 2026-12-02
/// in the tart guest). The glass keeps an accessibility element but no room (`ClearOnlyCell`:
/// a zero rect, the text takes its place), so it cannot be clicked: hiding it from
/// accessibility instead (the cell's `setAccessibilityElement(false)`, a filtered
/// `accessibilityChildren`) changed nothing in the tree and made the guest's XCUITest queries
/// time out in that sheet. Return searches, as on iOS. iOS keeps `.searchable` (PlayersSheet).
struct MacSearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    var identifier: String?
    /// VoiceOver's name for the field when the placeholder is not one ("Filter by name": the
    /// placeholder goes once text is typed); nil leaves the system's.
    var accessibilityLabel: String?
    /// Return in the field (iOS: `onSubmit(of: .search)`).
    var onSubmit: () -> Void = {}
    /// The system field with its magnifying glass (the Admin window's toolbar filter, where a
    /// field without one read as Refresh's); false: `ClearOnlyCell`, the Players sheet's.
    var showsSearchGlass = false

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = showsSearchGlass ? NSSearchField() : ClearOnlySearchField()
        field.placeholderString = prompt
        field.setAccessibilityPlaceholderValue(prompt)
        if let identifier { field.setAccessibilityIdentifier(identifier) }
        if let accessibilityLabel { field.setAccessibilityLabel(accessibilityLabel) }
        field.delegate = context.coordinator
        // the action also keeps Return here: a text field with no action hands Return to the
        // sheet's default button, the Players sheet's Done (`.sheetDone`, `.confirmationAction`),
        // which closed the sheet instead of searching (the control run of
        // PlayersSearchUITests.testReturnSearchesAndLeavesTheSheetUp in the tart guest, 2026-12-03)
        field.target = context.coordinator
        field.action = #selector(Coordinator.searched(_:))
        // the action on Return and on the clear button only, never per keystroke (the text
        // binding follows every keystroke through the delegate)
        field.sendsWholeSearchString = true
        field.sendsSearchStringImmediately = false
        field.stringValue = text
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    /// An NSSearchField with `ClearOnlyCell`.
    final class ClearOnlySearchField: NSSearchField {
        override class var cellClass: AnyClass? {
            get { ClearOnlyCell.self }
            set {}
        }
    }

    /// A search field cell with no magnifying glass: its button has no room (a zero rect), so
    /// the clear button is the field's one button that can be clicked.
    final class ClearOnlyCell: NSSearchFieldCell {
        override func searchButtonRect(forBounds rect: NSRect) -> NSRect { .zero }
        override func searchTextRect(forBounds rect: NSRect) -> NSRect {
            let full = super.searchTextRect(forBounds: rect)
            let glass = super.searchButtonRect(forBounds: rect)
            guard glass.width > 0, full.minX > glass.minX else { return full }
            return NSRect(x: glass.minX, y: full.minY, width: full.maxX - glass.minX, height: full.height)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: MacSearchField
        init(_ parent: MacSearchField) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSSearchField else { return }
            if parent.text != field.stringValue { parent.text = field.stringValue }
        }

        /// Return, or the clear button (which empties the field first).
        @objc func searched(_ field: NSSearchField) {
            if parent.text != field.stringValue { parent.text = field.stringValue }
            if !field.stringValue.isEmpty { parent.onSubmit() }
        }
    }
}
#endif
