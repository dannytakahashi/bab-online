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
    override func setUp() {
        super.setUp()
        // the Players sheet's and the avatar picker's pictures: never the network (a Debug
        // build's server is localhost:3000)
        OpponentHandNode.avatarLoader = StubAvatarLoader()
    }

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

    // MARK: - The cut chat, the scorecard and the avatar picker

    /// The cut chat as TournamentLobbyView presents it.
    private var cutChat: some View {
        TournamentChatView(showsTitle: true)
            .environmentObject(TournamentState())
            .environmentObject(AuthState())
            .environmentObject(SafetyState())
            .presentationDetents([.medium, .large])
            .sheetClosableOnMac(identifier: "tournamentChat.close")
            .sheetSizedOnMac()
    }

    /// The scorecard sheet as ScoreBarView presents it.
    private var scorecard: some View {
        ScorecardSheet().environmentObject(GameState())
            .sheetClosableOnMac(identifier: "scorecard.close")
            .sheetSizedOnMac()
    }

    func testTheCutChatTheScorecardAndTheAvatarPicker() {
        assertSized(present(cutChat), "cut chat")
        assertSized(present(scorecard), "scorecard")
        assertSized(present(AvatarPickerView(current: 3).environmentObject(ProfileState()).sheetSizedOnMac()), "avatar picker")
    }

    /// Presents `content` with a real binding (so the sheet's dismiss can close it).
    private struct Presenter<Content: View>: View {
        @State var shown = true
        let content: Content
        var body: some View { Color.clear.sheet(isPresented: $shown) { content } }
    }

    /// Presses Escape in `window` as AppKit does for a key down with no text field taking it
    /// (the window's key equivalents, where SwiftUI's `.cancelAction` shortcut answers).
    private func pressEscape(in window: NSWindow) -> Bool {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil,
                                           characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                           isARepeat: false, keyCode: 53) else { return false }
        return window.performKeyEquivalent(with: event)
    }

    /// Whether the sheet `content` shows closes on Escape, i.e. has a cancellation action (the
    /// close button; SwiftUI's accessibility tree is empty in a hosted unit test, so the button is
    /// reached by its key). iOS closes these sheets with a swipe down, which a Mac sheet does not
    /// have: with no such action they could not be closed at all.
    private func closesOnEscape<V: View>(_ content: V) -> Bool? {
        let w = TestWindow(size: CGSize(width: 1180, height: 820))
        w.host(Presenter(content: content))
        w.show()
        defer { w.hide() }
        var deadline = Date().addingTimeInterval(5)
        while w.window.attachedSheet == nil, Date() < deadline { spin(0.1) }
        spin(0.8)
        guard let sheet = w.window.attachedSheet else { return nil }
        _ = pressEscape(in: sheet)
        deadline = Date().addingTimeInterval(3)
        while w.window.attachedSheet != nil, Date() < deadline { spin(0.1) }
        return w.window.attachedSheet == nil
    }

    /// The control: the same sheets without `sheetClosableOnMac` stay up on Escape (so the checks
    /// below can fail); with it, Escape presses the close button and the sheet goes.
    func testTheCutChatAndTheScorecardCanBeClosed() {
        let bareChat = TournamentChatView(showsTitle: true)
            .environmentObject(TournamentState()).environmentObject(AuthState()).environmentObject(SafetyState())
            .sheetSizedOnMac()
        XCTAssertEqual(closesOnEscape(bareChat), false, "the cut chat without the close button (the bug)")
        XCTAssertEqual(closesOnEscape(ScorecardSheet().environmentObject(GameState()).sheetSizedOnMac()), false,
                       "the scorecard without the close button (the bug)")
        XCTAssertEqual(closesOnEscape(cutChat), true, "the cut chat closes")
        XCTAssertEqual(closesOnEscape(scorecard), true, "the scorecard closes")
    }
}
#endif
