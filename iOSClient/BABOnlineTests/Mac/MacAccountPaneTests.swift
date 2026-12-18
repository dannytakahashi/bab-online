#if os(macOS)
import XCTest
import SwiftUI
@testable import BAB_Online

/// The Mac's own Settings > Profile and Settings > Account (AccountPane+macOS: grouped Forms with
/// standard controls)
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

    /// The window's lifecycle on one GameHistoryState: the first opening asks once (the window's
    /// and the list's onAppear both run the rule), a return from a game page asks nothing, and a
    /// reopening after the close (which empties the state) asks again: the reopened window sat on
    /// "Loading..." for good (GameHistoryUITests.testTheAccountSheetClosedAndOpenedAsksAgain in
    /// the tart guest, 2026-12-03).
    func testEveryOpeningOfTheWindowAsksAndNothingElseDoes() {
        let state = GameHistoryState()
        var lists = 0
        state.sendList = { _ in lists += 1 }
        state.isReady = { true }
        state.schedule = { _, _ in {} }
        func appear() { if GameHistoryWindowRules.asks(isOpen: state.isOpen) { state.open() } }

        appear(); appear()  // the window's onAppear, then the list's
        XCTAssertEqual(lists, 1, "one request for the first opening")
        appear()  // back from a game page
        XCTAssertEqual(lists, 1, "the list is kept")
        state.close()  // the window closed (onDisappear)
        XCTAssertEqual(state.phase, .loading)
        appear(); appear()
        XCTAssertEqual(lists, 2, "a reopening asks again, once")
        XCTAssertEqual(GameHistoryWindowRules.startPath(), [], "each opening starts at the list")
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
        XCTAssertTrue(window.contains("GameHistoryListView(open: { GameHistoryWindowRules.push($0, onto: &path) })"))
        // every opening: back to the list, and the request if the close emptied the state
        XCTAssertTrue(window.contains("path = GameHistoryWindowRules.startPath()"))
        XCTAssertTrue(window.contains("if GameHistoryWindowRules.asks(isOpen: GameHistoryState.shared.isOpen) { GameHistoryState.shared.open() }"))
        let list = try source("BABOnline/Views/Profile/GameHistoryViews.swift")
        XCTAssertTrue(list.contains("if GameHistoryWindowRules.asks(isOpen: history.isOpen) { history.open() }"))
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
        // a change or deletion on its way holds its sheet: only the sheet hears the answer
        XCTAssertTrue(pane.contains(".interactiveDismissDisabled(isChanging)"))
        XCTAssertTrue(pane.contains(".disabled(isChanging)"))
        XCTAssertTrue(pane.contains(".interactiveDismissDisabled(isDeleting)"))
        XCTAssertTrue(pane.contains(".disabled(isDeleting)"))
        // the Mac's fields and buttons are the system's: no iOS chrome round them
        XCTAssertFalse(pane.contains("BABTextFieldStyle"))
        XCTAssertFalse(pane.contains("primaryButtonStyle"))
        XCTAssertTrue(pane.contains(".formStyle(.grouped)"))
    }

    /// The split (owner 2026-12-18): Profile is my picture, Game History and my record; Account
    /// is what follows the account, with Sign Out beside the name it signs out and Delete Account
    /// last, alone, with its consequence. Identifiers are the ones the single pane had.
    func testProfileAndAccountEachHoldTheirOwn() throws {
        let file = try source("BABOnline/Views/Settings/AccountPane+macOS.swift")
        let profile = try XCTUnwrap(file.components(separatedBy: "struct ProfilePane: View").last?
            .components(separatedBy: "struct AccountPane: View").first)
        let account = try XCTUnwrap(file.components(separatedBy: "struct AccountPane: View").last?
            .components(separatedBy: "// MARK: - Rows").first)
        for mine in ["AccountPaneHeader(", "\"account.gameHistory\"", "AccountPaneStatistics(", "AccountPaneTournaments(",
                     "AccountPaneBadges(", ".modifier(OwnProfileHost("] {
            XCTAssertTrue(profile.contains(mine), "Profile: \(mine)")
            XCTAssertFalse(account.contains(mine), "not in Account: \(mine)")
        }
        for theirs in ["\"account.signOut\"", "\"account.changePassword\"", "\"account.blockedUsers\"", "\"account.blockedSummary\"",
                       "\"account.delete\"", "\"account.signOutBlocked\"", "AccountPaneCopy.privacyURL", "AccountPaneCopy.termsURL",
                       ".sheet(item: $sheet)", "AccountPaneSheet.fixtureSheet"] {
            XCTAssertTrue(account.contains(theirs), "Account: \(theirs)")
            XCTAssertFalse(profile.contains(theirs), "not in Profile: \(theirs)")
        }
        // Game History's button is above the statistics, on the pane's first screen
        let body = try XCTUnwrap(profile.components(separatedBy: "Form {").dropFirst().first?.components(separatedBy: ".formStyle").first)
        let order = ["header", "historySection", "statistics", "AccountPaneTournaments", "AccountPaneBadges"].map { body.range(of: $0)?.lowerBound }
        XCTAssertFalse(order.contains(nil), "\(order)")
        XCTAssertEqual(order.compactMap { $0 }, order.compactMap { $0 }.sorted())
        // Account: who is signed in with Sign Out, then the password and the block list; legal; Delete last
        let form = try XCTUnwrap(account.components(separatedBy: "Form {").dropFirst().first?.components(separatedBy: ".formStyle").first)
        XCTAssertEqual(form.split(whereSeparator: \.isWhitespace).map(String.init), ["securitySection", "legalSection", "deleteSection", "}"])
        let rows = ["\"account.signOut\"", "\"account.changePassword\"", "\"account.blockedUsers\"", "AccountPaneCopy.privacyURL", "\"account.delete\""]
            .map { account.range(of: $0)?.lowerBound }
        XCTAssertEqual(rows.compactMap { $0 }, rows.compactMap { $0 }.sorted())
        XCTAssertEqual(AccountPaneCopy.deleteSummary, "Permanently deletes your account, statistics, and profile.")
    }

    func testEverySheetHasItsFixtureName() {
        XCTAssertEqual(AccountPaneSheet(rawValue: "changePassword"), .changePassword)
        XCTAssertEqual(AccountPaneSheet(rawValue: "blockedUsers"), .blockedUsers)
        XCTAssertEqual(AccountPaneSheet(rawValue: "deleteAccount"), .deleteAccount)
        XCTAssertEqual(Set(AccountPaneSheet.allCases.map(\.id)).count, AccountPaneSheet.allCases.count)
    }

    // MARK: Choose Photo's file panel (the 2026-12-06 root cause)

    /// Choose Photo (Upload Photo until 2026-12-06) did nothing on the Mac: AccountPane read
    /// `@Environment(\.importOwnPicture)` as its own property while OwnProfileHost set it on the
    /// pane's own Form, so the pane saw the environment above the Form (nil) and the button's
    /// `importOwnPicture?.open()` was a no-op. The rule, hosted for real: a view below
    /// OwnPictureImporter reads the request and opening it asks for the panel; a view that
    /// applies the importer in its own body and reads its own property (the bug's shape) sees nil.
    func testTheFilePanelsRequestIsReadBelowItsModifier() throws {
        let graph = AppGraph()
        var below: OwnPictureImportRequest?
        var selfReader: OwnPictureImportRequest?? = .none
        let window = TestWindow(size: CGSize(width: 200, height: 100))
        defer { window.hide() }
        window.host(VStack {
            ImportRequestProbe { below = $0 }.modifier(OwnPictureImporter())
            SelfReadingPane { selfReader = .some($0) }
        }.inject(graph))
        window.show()
        window.layout()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let request = try XCTUnwrap(below, "a view below the importer reads the request")
        XCTAssertFalse(request.showsImporter)
        request.open()
        XCTAssertTrue(request.showsImporter, "opening it asks for the file panel")
        XCTAssertEqual(selfReader.map { $0 == nil }, true, "a view reading its own modifier's value sees nil")

        // and the pane keeps the reader below the Form
        let pane = try source("BABOnline/Views/Settings/AccountPane+macOS.swift")
        let header = try source("BABOnline/Views/Settings/AccountPaneHeader+macOS.swift")
        XCTAssertTrue(pane.contains(".modifier(OwnProfileHost("), "the host (and its importer) is on the Form")
        XCTAssertFalse(pane.contains("\\.importOwnPicture"), "AccountPane must not read the request itself")
        XCTAssertTrue(pane.contains("AccountPaneHeader(showsAvatarPicker:"), "the header is a child of the Form")
        XCTAssertTrue(header.contains("@Environment(\\.importOwnPicture)"), "the header reads it")
        XCTAssertTrue(header.contains("importOwnPicture?.open()"))
        XCTAssertTrue(header.contains("importOwnPicture == nil"), "a lost request shows as a disabled button, never a dead one")
    }

    // MARK: The agents' probe

    func testTheSettingsHeightIsThePanesWithoutTheFlag() {
        XCTAssertNil(UserDefaults.standard.object(forKey: "uiSettingsHeight"))
        for pane in MacSettingsView.Pane.allCases {
            XCTAssertEqual(MacSettingsView.height(pane), pane.size.height, "\(pane)")
        }
    }
}
/// Reads the file panel's request from below OwnPictureImporter.
private struct ImportRequestProbe: View {
    let seen: (OwnPictureImportRequest?) -> Void
    @Environment(\.importOwnPicture) private var request
    var body: some View { Color.clear.frame(width: 10, height: 10).onAppear { seen(request) } }
}

/// The bug's shape: applies the importer in its own body and reads its own property.
private struct SelfReadingPane: View {
    let seen: (OwnPictureImportRequest?) -> Void
    @Environment(\.importOwnPicture) private var request
    var body: some View {
        Color.clear.frame(width: 10, height: 10)
            .onAppear { seen(request) }
            .modifier(OwnPictureImporter())
    }
}
#endif
