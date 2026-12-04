#if os(macOS)
import XCTest
@testable import BAB_Online

/// The Mac's own Settings > Account (AccountPane+macOS: a grouped Form with standard controls)
/// and Game History in its own window (GameHistoryWindow+macOS): the pure rules, and what the
/// views must keep, read from the checkout where a view's wiring is not reachable from a test.
@MainActor
final class MacAccountPaneTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    // MARK: Words

    func testTheBlockedUsersSummary() {
        XCTAssertEqual(AccountPaneCopy.blockedSummary([String]()), "No one")
        XCTAssertEqual(AccountPaneCopy.blockedSummary(["kim"]), "kim")
        XCTAssertEqual(AccountPaneCopy.blockedSummary(["kim", "hal"]), "hal and kim", "sorted")
        XCTAssertEqual(AccountPaneCopy.blockedSummary(Set(["kim", "hal", "jon"])), "3 people")
    }

    func testTheLegalLinksAreTheSheets() throws {
        let sheet = try source("BABOnline/Views/MainRoom/AccountSettingsView.swift")
        for url in [AccountPaneCopy.privacyURL, AccountPaneCopy.termsURL] {
            XCTAssertTrue(sheet.contains(url.absoluteString), "\(url) is the iOS sheet's link too")
        }
    }

    // MARK: Game History's window

    func testTheGameHistoryWindow() {
        XCTAssertEqual(MacWindowID.gameHistory, "gameHistory")
        XCTAssertNotEqual(MacWindowID.gameHistory, MacWindowID.stats)
        XCTAssertFalse(MacAuxWindowRules.gameHistoryStaysOpen(screen: .signIn), "mine only: closes on sign-out")
        XCTAssertFalse(MacAuxWindowRules.gameHistoryStaysOpen(screen: .register))
        for screen in [AppState.Screen.mainRoom, .gameLobby, .tournamentLobby, .game] {
            XCTAssertTrue(MacAuxWindowRules.gameHistoryStaysOpen(screen: screen), "\(screen)")
        }
    }

    func testTheWindowsLaunchPath() {
        XCTAssertEqual(GameHistoryWindowRules.fixturePath(nil), [])
        XCTAssertEqual(GameHistoryWindowRules.fixturePath(""), [])
        XCTAssertEqual(GameHistoryWindowRules.fixturePath("fx-1"), [.game("fx-1")])
        XCTAssertEqual(GameHistoryWindowRules.fixturePath("fx-1:3"), [.game("fx-1"), .hand("fx-1", 3)])
        XCTAssertEqual(GameHistoryWindowRules.fixturePath("fx-1:x"), [.game("fx-1")])
    }

    /// The window empties GameHistoryState when it goes and closes itself off the signed-in
    /// screens and with the main window; Account's button and View's menu item open it.
    func testTheWindowIsMineOnlyAndOpensFromAccountAndTheMenu() throws {
        let window = try source("BABOnline/Views/Profile/GameHistoryWindow+macOS.swift")
        XCTAssertTrue(window.contains(".onDisappear { GameHistoryState.shared.close() }"))
        XCTAssertTrue(window.contains("if !MacAuxWindowRules.gameHistoryStaysOpen(screen: screen) { close() }"))
        XCTAssertTrue(window.contains("MacWindowCloseGuard.isMainWindow(window) { close() }"))
        XCTAssertTrue(window.contains("GameHistoryListView(open: { path.append($0) })"))
        let pane = try source("BABOnline/Views/Settings/AccountPane+macOS.swift")
        XCTAssertTrue(pane.contains("openWindow(id: MacWindowID.gameHistory)"))
        XCTAssertFalse(pane.contains("MacPushRow"), "no push inside the Settings window")
        let commands = try source("BABOnline/App/BABCommands.swift")
        XCTAssertTrue(commands.contains("Button(\"Show Game History\") { openWindow(id: MacWindowID.gameHistory) }"))
        let windows = try source("BABOnline/App/MacAuxWindows.swift")
        XCTAssertTrue(windows.contains("Window(\"Game History\", id: MacWindowID.gameHistory)"))
    }

    // MARK: Safety of the account actions

    /// Sign Out asks first, Delete Account needs the password, and both re-check the rule that
    /// keeps them off a seat or a lobby at the moment they act.
    func testTheAccountActionsKeepTheirSafetyRules() throws {
        let pane = try source("BABOnline/Views/Settings/AccountPane+macOS.swift")
        XCTAssertTrue(pane.contains(".alert(\"Sign out of BAB Online?\""))
        XCTAssertTrue(pane.contains("AccountActionsRule.blockedReason(inSettingsWindow: true, screen: appState.screen)"))
        XCTAssertTrue(pane.contains("Button(\"Delete Account\\u{2026}\", role: .destructive)"))
        XCTAssertTrue(pane.contains("AuthEmitter.deleteAccount(password:"))
        XCTAssertTrue(pane.contains(".disabled(password.isEmpty"), "Delete waits for the password")
        // the Mac's fields and buttons are the system's: no iOS chrome round them
        XCTAssertFalse(pane.contains("BABTextFieldStyle"))
        XCTAssertFalse(pane.contains("primaryButtonStyle"))
        XCTAssertTrue(pane.contains(".formStyle(.grouped)"))
    }

    func testEverySheetHasItsFixtureName() {
        XCTAssertEqual(AccountPaneSheet(rawValue: "changePassword"), .changePassword)
        XCTAssertEqual(AccountPaneSheet(rawValue: "blockedUsers"), .blockedUsers)
        XCTAssertEqual(AccountPaneSheet(rawValue: "deleteAccount"), .deleteAccount)
        XCTAssertEqual(Set(AccountPaneSheet.allCases.map(\.id)).count, AccountPaneSheet.allCases.count)
    }

    // MARK: The agents' probe

    func testTheSettingsHeightIsThePanesWithoutTheFlag() {
        XCTAssertNil(UserDefaults.standard.object(forKey: "uiSettingsHeight"))
        for pane in MacSettingsView.Pane.allCases {
            XCTAssertEqual(MacSettingsView.height(pane), pane.size.height, "\(pane)")
        }
    }
}
#endif
