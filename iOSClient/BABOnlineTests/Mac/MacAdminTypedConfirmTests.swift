#if os(macOS)
import XCTest
import AppKit
import SwiftUI
@testable import BAB_Online

/// The Admin window's typed confirmations and rename on the Mac (AdminSheets+macOS, 2026-12-05):
/// plain Mac sheets sized to their content (no navigation bar, no List), Cancel on Escape, the
/// action only on the exact name, a refusal that keeps the sheet up, nothing closing it while the
/// request is in flight. The fields are typed into through AppKit's field editor (SwiftUI's
/// accessibility tree is empty in a hosted test).
@MainActor
final class MacAdminTypedConfirmTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private let deleteSpec = AdminCopy.deleteAccountConfirm("AlexandraKowalczyk20")

    /// Presents `content` with a real binding, so the sheet's own dismiss can close it.
    private struct Presenter<Content: View>: View {
        @State var shown = true
        let content: Content
        var body: some View { Color.clear.sheet(isPresented: $shown) { content } }
    }

    private func present<V: View>(_ content: V, _ w: TestWindow) -> NSWindow? {
        w.host(Presenter(content: content))
        w.show()
        let deadline = Date().addingTimeInterval(5)
        while w.window.attachedSheet == nil, Date() < deadline { spin(0.1) }
        spin(0.8)
        return w.window.attachedSheet
    }

    private func key(_ chars: String, code: UInt16, in window: NSWindow) -> Bool {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, characters: chars,
                                           charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) else { return false }
        return window.performKeyEquivalent(with: event)
    }

    private func waitGone(_ w: TestWindow, _ seconds: TimeInterval = 3) {
        let deadline = Date().addingTimeInterval(seconds)
        while w.window.attachedSheet != nil, Date() < deadline { spin(0.1) }
    }

    private func hasTable(_ v: NSView) -> Bool { v is NSTableView || v.subviews.contains(where: hasTable) }

    /// The sheet's editable text fields, top first.
    private func fields(_ sheet: NSWindow) -> [NSTextField] {
        func all(_ v: NSView) -> [NSTextField] {
            ((v as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? []) + v.subviews.flatMap(all)
        }
        guard let content = sheet.contentView else { return [] }
        return all(content).sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
    }

    /// Replaces `field`'s text through the field editor, as typing does.
    private func type(_ text: String, into field: NSTextField, in sheet: NSWindow) -> NSTextView? {
        sheet.makeFirstResponder(field)
        guard let editor = field.currentEditor() as? NSTextView else { return nil }
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        spin(0.2)
        return editor
    }

    private static func refused(_ message: String) -> AdminResponse {
        AdminResponse(["requestId": "r1", "action": "deleteAccount", "ok": false, "error": "refused", "message": message])
    }

    private static let done = AdminResponse(["requestId": "r2", "action": "deleteAccount", "ok": true])

    // MARK: The sheets

    /// Both shared entry points are Mac sheets: their own width, a height from their content
    /// (neither the 520 x 560 form size nor a collapsed List), no table inside, inside the
    /// smallest Admin window. The control: a List-based sheet does have a table.
    func testTheSheetsArePlainMacSheetsSizedToTheirContent() throws {
        let sheets: [(String, AnyView)] = [
            ("delete account", AnyView(AdminTypedConfirmSheet(spec: deleteSpec) { _ in nil })),
            ("free name", AnyView(AdminTypedConfirmSheet(spec: AdminCopy.freeNameConfirm("pat", heldUntil: Date())) { _ in nil })),
            ("rename", AnyView(AdminRenameSheet(oldName: "AlexandraKowalczyk20") { _, _ in nil })),
        ]
        for (what, view) in sheets {
            let w = TestWindow(size: MacAuxWindowRules.adminDefaultSize)
            defer { w.hide() }
            let sheet = try XCTUnwrap(present(view, w), what)
            let size = sheet.frame.size
            XCTAssertEqual(size.width, AdminSheetsMac.width, accuracy: 2, "\(what): \(size)")
            XCTAssertGreaterThan(size.height, 150, "\(what): the title, lines, field and buttons: \(size)")
            XCTAssertLessThan(size.height, MacSheet.minSize.height, "\(what): sized to its content, not the form size: \(size)")
            XCTAssertLessThanOrEqual(size.height, MacAuxWindowRules.adminMinSize.height - 60, what)
            XCTAssertFalse(sheet.contentView.map(hasTable) ?? true, "\(what): no List chrome in the Mac sheet")
            XCTAssertEqual(fields(sheet).count, what == "rename" ? 2 : 1, "\(what): its fields")
        }

        let control = TestWindow(size: MacAuxWindowRules.adminDefaultSize)
        defer { control.hide() }
        let listSheet = try XCTUnwrap(present(List { Text("row") }.sheetSizedOnMac(), control))
        XCTAssertTrue(listSheet.contentView.map(hasTable) ?? false, "the control: a List's sheet holds a table")
    }

    /// Escape is Cancel.
    func testEscapeCancels() throws {
        for view in [AnyView(AdminTypedConfirmSheet(spec: deleteSpec) { _ in nil }),
                     AnyView(AdminRenameSheet(oldName: "hal") { _, _ in nil })] {
            let w = TestWindow(size: MacAuxWindowRules.adminDefaultSize)
            defer { w.hide() }
            let sheet = try XCTUnwrap(present(view, w))
            _ = key("\u{1b}", code: 53, in: sheet)
            waitGone(w)
            XCTAssertNil(w.window.attachedSheet, "Escape closes the sheet")
        }
    }

    /// Return in the field runs the action only on the exact name; a refusal keeps the sheet up,
    /// and the next answer that works closes it.
    func testReturnRunsOnlyTheExactNameAndARefusalKeepsTheSheet() throws {
        var sent: [String] = []
        var answers = [Self.refused("hal is in a game right now."), Self.done]
        let spec = AdminCopy.deleteAccountConfirm("hal")
        let w = TestWindow(size: MacAuxWindowRules.adminDefaultSize)
        defer { w.hide() }
        let sheet = try XCTUnwrap(present(AdminTypedConfirmSheet(spec: spec) { typed in
            sent.append(typed)
            return answers.removeFirst()
        }, w))
        let field = try XCTUnwrap(fields(sheet).first)

        for wrong in ["Hal", "hal ", "ha"] {
            let editor = try XCTUnwrap(type(wrong, into: field, in: sheet), "the field takes typing")
            editor.insertNewline(nil)
            spin(0.3)
        }
        XCTAssertEqual(sent, [], "capitals, a trailing space and a short name run nothing")

        var editor = try XCTUnwrap(type("hal", into: field, in: sheet))
        editor.insertNewline(nil)
        spin(0.6)
        XCTAssertEqual(sent, ["hal"])
        XCTAssertNotNil(w.window.attachedSheet, "a refusal keeps the sheet up")

        editor = try XCTUnwrap(type("hal", into: field, in: sheet), "the field still takes typing after a refusal")
        editor.insertNewline(nil)
        waitGone(w)
        XCTAssertEqual(sent, ["hal", "hal"])
        XCTAssertNil(w.window.attachedSheet, "the answer that worked closes the sheet")
    }

    /// While the request is in flight Escape does nothing (Cancel is disabled): the action may
    /// already be happening.
    func testNothingClosesTheSheetWhileTheRequestIsInFlight() throws {
        var release: CheckedContinuation<Void, Never>?
        let spec = AdminCopy.deleteAccountConfirm("hal")
        let w = TestWindow(size: MacAuxWindowRules.adminDefaultSize)
        defer { w.hide() }
        let sheet = try XCTUnwrap(present(AdminTypedConfirmSheet(spec: spec) { _ in
            await withCheckedContinuation { release = $0 }
            return Self.refused("Refused.")
        }, w))
        let editor = try XCTUnwrap(type("hal", into: try XCTUnwrap(fields(sheet).first), in: sheet))
        editor.insertNewline(nil)
        spin(0.4)
        XCTAssertNotNil(release, "the request went out")
        _ = key("\u{1b}", code: 53, in: sheet)
        waitGone(w, 1.0)
        XCTAssertNotNil(w.window.attachedSheet, "Escape waits for the answer")
        release?.resume()
        spin(0.4)
        _ = key("\u{1b}", code: 53, in: sheet)
        waitGone(w)
        XCTAssertNil(w.window.attachedSheet, "after the answer Escape cancels again")
    }

    /// Rename: Return is the Rename button, enabled only when the second field matches exactly.
    func testRenameReturnIsRenameOnlyWhenTheNamesAgree() throws {
        var sent: [[String]] = []
        let w = TestWindow(size: MacAuxWindowRules.adminDefaultSize)
        defer { w.hide() }
        let sheet = try XCTUnwrap(present(AdminRenameSheet(oldName: "alan2") { new, again in
            sent.append([new, again])
            return sent.count == 1 ? Self.refused("That name is taken.") : Self.done
        }, w))
        let two = fields(sheet)
        XCTAssertEqual(two.count, 2)
        let (newField, againField) = (two[0], two[1])
        _ = type("kim", into: newField, in: sheet)
        _ = type("Kim", into: againField, in: sheet)
        _ = key("\r", code: 36, in: sheet)
        spin(0.4)
        XCTAssertEqual(sent, [], "the second field must match exactly")

        _ = type("kim", into: againField, in: sheet)
        _ = key("\r", code: 36, in: sheet)
        spin(0.6)
        XCTAssertEqual(sent, [["kim", "kim"]])
        XCTAssertNotNil(w.window.attachedSheet, "a refusal keeps the sheet up")

        _ = type("Alan Two", into: newField, in: sheet)
        _ = type("Alan Two", into: againField, in: sheet)
        _ = key("\r", code: 36, in: sheet)
        waitGone(w)
        XCTAssertEqual(sent.last, ["Alan Two", "Alan Two"])
        XCTAssertNil(w.window.attachedSheet)
    }

    // MARK: Words and the rules kept

    func testTheWords() {
        XCTAssertEqual(AdminSheetsMac.renameTitle("kim"), "Rename kim")
        XCTAssertEqual(String(AdminSheetsMac.typePrompt("hal").characters), "Type hal to confirm:")
        let bold = AdminSheetsMac.typePrompt("hal").runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }
        XCTAssertEqual(bold.count, 1, "the name alone is bold")
    }

    /// What a hosted test cannot read, read from the checkout: the iOS identifiers on the Mac
    /// controls (AdminPanelUITests reads both), the destructive button never the default, no
    /// felt colours, and the shared entry points switch to the Mac sheets behind the platform.
    func testTheSheetsKeepTheIOSRules() throws {
        let mac = try source("BABOnline/Views/Admin/AdminSheets+macOS.swift")
        for id in ["admin.confirm.title", "admin.confirm.field", "admin.confirm.alert", "admin.confirm.cancel",
                   "admin.confirm.submit", "admin.rename.new", "admin.rename.again", "admin.rename.summary",
                   "admin.rename.alert", "admin.rename.cancel", "admin.rename.submit"] {
            XCTAssertTrue(mac.contains("\"\(id)\""), id)
        }
        XCTAssertFalse(mac.contains("Theme."), "the system's colours, never the felt's")
        XCTAssertFalse(mac.contains("NavigationStack"))
        XCTAssertFalse(mac.contains("List {"))
        XCTAssertEqual(mac.components(separatedBy: ".keyboardShortcut(.cancelAction)").count - 1, 2, "Cancel on Escape in both")
        XCTAssertEqual(mac.components(separatedBy: ".keyboardShortcut(.defaultAction)").count - 1, 1, "only Rename is a default button")
        XCTAssertEqual(mac.components(separatedBy: ".interactiveDismissDisabled(busy)").count - 1, 2)
        let shared = try source("BABOnline/Views/Admin/AdminSheets.swift")
        XCTAssertTrue(shared.contains("#if os(macOS)\n        // a native Mac sheet, the same rules (AdminSheets+macOS)\n        AdminTypedConfirmMacSheet(spec: spec, submit: submit)\n        #else\n        iosBody\n        #endif"))
        XCTAssertTrue(shared.contains("#if os(macOS)\n        // a native Mac sheet, the same rules (AdminSheets+macOS)\n        AdminRenameMacSheet(oldName: oldName, submit: submit)\n        #else\n        iosBody\n        #endif"))
    }
}
#endif
