#if os(macOS)
import XCTest
import AppKit
import SwiftUI
@testable import BAB_Online

/// The Mac's sheets that do not size to their content (`sheetSizedOnMac`, View+Platform+macOS):
/// each is presented over an off-screen window as the app presents it and its sheet window is
/// measured. A Mac sheet takes its content's ideal size, a few points for a List, so these sheets
/// came up 470 x 80 to 113 pt with their rows and fields outside (the macOS UI tests in the tart
/// guest, 2026-12-02), and the voice panel's NavigationView was a sidebar split. iOS's sheets are
/// untouched (the iOS half returns `self`).
@MainActor
final class MacSheetSizingTests: XCTestCase {
    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// The sheet window `content` gets over a 1180 x 820 window (the app's), and whether its views
    /// hold a split view (a NavigationView's sidebar).
    private func present<V: View>(_ content: V) -> (size: CGSize, split: Bool)? {
        let w = TestWindow(size: CGSize(width: 1180, height: 820))
        w.host(Color.clear.sheet(isPresented: .constant(true)) { content })
        w.show()
        defer { w.hide() }
        let deadline = Date().addingTimeInterval(5)
        while w.window.attachedSheet == nil, Date() < deadline { spin(0.1) }
        spin(0.8)
        guard let sheet = w.window.attachedSheet else { return nil }
        func hasSplit(_ v: NSView) -> Bool { v is NSSplitView || v.subviews.contains(where: hasSplit) }
        return (sheet.frame.size, sheet.contentView.map(hasSplit) ?? false)
    }

    private func assertSized(_ result: (size: CGSize, split: Bool)?, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let result else { return XCTFail("\(what): no sheet", file: file, line: line) }
        XCTAssertGreaterThanOrEqual(result.size.width, MacSheet.minSize.width, "\(what): \(result.size)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(result.size.height, MacSheet.minSize.height, "\(what): \(result.size)", file: file, line: line)
        XCTAssertFalse(result.split, "\(what): a split view", file: file, line: line)
    }

    private var rows: some View {
        NavigationStack {
            List { ForEach(0..<30, id: \.self) { Text("row \($0)") } }
                .navigationTitle("Rows")
        }
    }

    /// The control: without the modifier a List's sheet collapses (so the checks below can fail),
    /// and with it the sheet has the form size.
    func testAListsSheetIsCollapsedWithoutTheModifierAndSizedWithIt() {
        let bare = present(rows)
        XCTAssertNotNil(bare)
        XCTAssertLessThan(bare?.size.height ?? 0, 200, "a bare List's sheet (the bug this modifier fixes): \(String(describing: bare?.size))")
        assertSized(present(rows.sheetSizedOnMac()), "a List with sheetSizedOnMac")
    }

    func testTheSmallestWindowHoldsTheSheet() {
        XCTAssertLessThanOrEqual(MacSheet.minSize.width, MacWindow.minSize.width - 80)
        XCTAssertLessThanOrEqual(MacSheet.minSize.height, MacWindow.minSize.height - 60)
    }

    func testThePlayersSheet() {
        let main = MainRoomState()
        main.onlineUsers = ["ivy", "kim", "hal", "jon", "ora", "max", "pat"]
        assertSized(present(PlayersSheet().environmentObject(main).environmentObject(AuthState())), "Players")
    }

    func testTheAdminSheets() {
        let spec = AdminTypedConfirm(title: "Delete hal?", lines: ["Their games stay."], expected: "hal", confirmLabel: "Delete account")
        assertSized(present(AdminTypedConfirmSheet(spec: spec) { _ in nil }), "typed confirm")
        assertSized(present(AdminRenameSheet(oldName: "hal") { _, _ in nil }), "rename")
        let link = AdminResetLink(username: "hal", url: "https://example.invalid/reset#x", expiresAt: nil)
        assertSized(present(AdminResetLinkSheet(link: link, admin: AdminState())), "reset link")
    }

    /// A NavigationStack on the Mac, never the NavigationView's sidebar split.
    func testTheVoicePanel() {
        assertSized(present(VoicePanelSheet()), "voice panel")
    }
}
#endif
