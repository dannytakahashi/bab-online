#if os(macOS)
import XCTest
import AppKit
import SwiftUI
@testable import BAB_Online

/// The reset link's sheet on the Mac (AdminResetLinkSheet+macOS, 2026-12-04): a plain Mac sheet
/// sized to its content (no navigation bar, no List), closed only by Done (Return presses it,
/// Escape does nothing), Copy and Cmd-C through `Pasteboard.copySecret` (this Mac only, concealed,
/// cleared at the link's expiry). The pasteboard checks use a named pasteboard, never the user's.
@MainActor
final class MacAdminResetLinkTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    private var boards: [NSPasteboard] = []

    override func tearDown() {
        boards.forEach { $0.releaseGlobally() }
        boards = []
        super.tearDown()
    }

    private func scratchBoard() -> NSPasteboard {
        let b = NSPasteboard(name: NSPasteboard.Name("bab.test.resetLink.\(UUID().uuidString)"))
        boards.append(b)
        return b
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private let link = AdminResetLink(username: "AlexandraKowalczyk20",
                                      url: "https://bab.invalid/reset#" + String(repeating: "T", count: 43),
                                      expiresAt: Date().addingTimeInterval(3600))

    /// Presents `content` with a real binding, so the sheet's own dismiss can close it.
    private struct Presenter<Content: View>: View {
        @State var shown = true
        let content: Content
        var body: some View { Color.clear.sheet(isPresented: $shown) { content } }
    }

    /// The sheet window of `content` over a window the Admin window's default size.
    private func present<V: View>(_ content: V, _ w: TestWindow) -> NSWindow? {
        w.host(Presenter(content: content))
        w.show()
        let deadline = Date().addingTimeInterval(5)
        while w.window.attachedSheet == nil, Date() < deadline { spin(0.1) }
        spin(0.8)
        return w.window.attachedSheet
    }

    private func key(_ chars: String, code: UInt16, _ flags: NSEvent.ModifierFlags = [], in window: NSWindow) -> Bool {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, characters: chars,
                                           charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) else { return false }
        return window.performKeyEquivalent(with: event)
    }

    private func waitGone(_ w: TestWindow, _ seconds: TimeInterval = 3) {
        let deadline = Date().addingTimeInterval(seconds)
        while w.window.attachedSheet != nil, Date() < deadline { spin(0.1) }
    }

    private func hasTable(_ v: NSView) -> Bool { v is NSTableView || v.subviews.contains(where: hasTable) }

    // MARK: The sheet

    /// The shared entry point (the window presents AdminResetLinkSheet) is the Mac sheet: its own
    /// width, a height from its content (neither the 520 x 560 form size nor a collapsed List),
    /// no table inside (the iOS sheet is a List: an NSTableView on the Mac), inside the smallest
    /// Admin window. The control: a List-based sheet does have a table.
    func testTheSheetIsAPlainMacSheetSizedToItsContent() throws {
        let w = TestWindow(size: MacAuxWindowRules.adminDefaultSize)
        defer { w.hide() }
        let sheet = try XCTUnwrap(present(AdminResetLinkSheet(link: link, admin: AdminState()), w))
        let size = sheet.frame.size
        XCTAssertEqual(size.width, AdminResetLinkMac.width, accuracy: 2, "\(size)")
        XCTAssertGreaterThan(size.height, 150, "the title, note, link and buttons: \(size)")
        XCTAssertLessThan(size.height, MacSheet.minSize.height, "sized to its content, not the form size: \(size)")
        XCTAssertLessThanOrEqual(size.width, MacAuxWindowRules.adminMinSize.width - 80)
        XCTAssertLessThanOrEqual(size.height, MacAuxWindowRules.adminMinSize.height - 60)
        XCTAssertFalse(sheet.contentView.map(hasTable) ?? true, "no List chrome in the Mac sheet")
        w.hide()

        let control = TestWindow(size: MacAuxWindowRules.adminDefaultSize)
        defer { control.hide() }
        let listSheet = try XCTUnwrap(present(List { Text("row") }.sheetSizedOnMac(), control))
        XCTAssertTrue(listSheet.contentView.map(hasTable) ?? false, "the control: a List's sheet holds a table")
    }

    /// Shown once: Escape (a sheet's cancel key) leaves it up, Return presses Done.
    func testEscapeKeepsTheSheetAndReturnIsDone() throws {
        let w = TestWindow(size: MacAuxWindowRules.adminDefaultSize)
        defer { w.hide() }
        let sheet = try XCTUnwrap(present(AdminResetLinkSheet(link: link, admin: AdminState()), w))
        _ = key("\u{1b}", code: 53, in: sheet)
        waitGone(w, 1.5)
        XCTAssertNotNil(w.window.attachedSheet, "Escape does not close a link shown once")
        _ = key("\r", code: 36, in: sheet)
        waitGone(w)
        XCTAssertNil(w.window.attachedSheet, "Return is Done")
    }

    /// Cmd-C in the sheet is Copy: the link on the given pasteboard with the concealed marker, the
    /// user's own clipboard untouched; the sheet stays up.
    func testCommandCCopiesThroughTheSecretPath() throws {
        let board = scratchBoard()
        let general = NSPasteboard.general.changeCount
        let w = TestWindow(size: MacAuxWindowRules.adminDefaultSize)
        defer { w.hide() }
        let sheet = try XCTUnwrap(present(AdminResetLinkMacSheet(link: link, admin: AdminState(), board: board), w))
        XCTAssertTrue(key("c", code: 8, .command, in: sheet), "Cmd-C is the Copy button's")
        spin(0.3)
        XCTAssertEqual(board.string(forType: .string), link.url)
        XCTAssertTrue(board.types?.contains(Pasteboard.concealedType) ?? false, "\(String(describing: board.types))")
        XCTAssertEqual(NSPasteboard.general.changeCount, general, "the user's clipboard is not touched by the test")
        XCTAssertNotNil(w.window.attachedSheet, "copying keeps the sheet up")
    }

    // MARK: The pasteboard

    func testACopiedSecretIsConcealedAndClearedWhenItExpires() {
        let board = scratchBoard()
        Pasteboard.copySecret("https://bab.invalid/reset#abc", expiresAt: Date().addingTimeInterval(0.4), on: board)
        XCTAssertEqual(board.string(forType: .string), "https://bab.invalid/reset#abc")
        XCTAssertTrue(board.types?.contains(Pasteboard.concealedType) ?? false)
        spin(1.0)
        XCTAssertNil(board.string(forType: .string), "gone at the link's expiry")

        // something copied since: left alone
        Pasteboard.copySecret("https://bab.invalid/reset#def", expiresAt: Date().addingTimeInterval(0.4), on: board)
        board.clearContents()
        board.setString("the player's own text", forType: .string)
        spin(1.0)
        XCTAssertEqual(board.string(forType: .string), "the player's own text")

        // no expiry: kept
        Pasteboard.copySecret("https://bab.invalid/reset#ghi", expiresAt: nil, on: board)
        spin(0.3)
        XCTAssertEqual(board.string(forType: .string), "https://bab.invalid/reset#ghi")
    }

    // MARK: Words and the rules kept

    func testTheWords() {
        XCTAssertEqual(AdminResetLinkMac.title("kim"), "Reset Link for kim")
        XCTAssertTrue(AdminResetLinkMac.copyHelp.contains("this Mac"))
        XCTAssertTrue(AdminResetLinkMac.copyHelp.contains("expires"))
        XCTAssertEqual(Pasteboard.concealedType.rawValue, "org.nspasteboard.ConcealedType")
    }

    /// What a hosted test cannot read (SwiftUI's accessibility tree is empty there), read from the
    /// checkout: VoiceOver gets the spoken words, never the link; the iOS sheet stays the iOS
    /// view behind the platform switch; the window still presents the shared sheet.
    func testTheSheetKeepsTheIOSRules() throws {
        let mac = try source("BABOnline/Views/Admin/AdminResetLinkSheet+macOS.swift")
        XCTAssertTrue(mac.contains(".accessibilityValue(AdminCopy.resetLinkSpoken)"))
        XCTAssertFalse(mac.contains(".accessibilityValue(link.url)"))
        XCTAssertTrue(mac.contains(".interactiveDismissDisabled()"))
        XCTAssertTrue(mac.contains(".keyboardShortcut(.defaultAction)"))
        XCTAssertFalse(mac.contains(".cancelAction"), "no cancel: the link is shown once")
        XCTAssertTrue(mac.contains("Pasteboard.copySecret(link.url, expiresAt: link.expiresAt"))
        XCTAssertFalse(mac.contains("print("))
        let shared = try source("BABOnline/Views/Admin/AdminSheets.swift")
        XCTAssertTrue(shared.contains("#if os(macOS)\n        // a native Mac sheet, the same rules (AdminResetLinkSheet+macOS)\n        AdminResetLinkMacSheet(link: link, admin: admin)\n        #else\n        iosBody\n        #endif"))
        let window = try source("BABOnline/Views/Admin/AdminWindow+macOS.swift")
        XCTAssertTrue(window.contains(".sheet(item: $admin.resetLink) { AdminResetLinkSheet(link: $0, admin: admin) }"))
    }
}
#endif
