#if os(macOS)
import XCTest
import SwiftUI
@testable import BAB_Online

/// Another player's profile on the Mac as a native Form (owner 2026-12-04: the profile "seems
/// wrong, feels like it should slide in from the right maybe and be styled like the native design
/// you used elsewhere?"): which presentation each place gets, the inspector following the
/// selection, Report / Block only for another account, the toggle's words, and what the views
/// must be built from, read from the checkout (the Form and Settings > Account's shared sections,
/// no felt; the state machine is still PlayerProfileView's; the iOS page unchanged).
@MainActor
final class MacPlayerProfileFormTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    // MARK: Presentation per place

    func testEachPlaceGetsItsPresentation() {
        let expected: [MacProfileEntry: MacProfilePresentation] = [
            .playersWindow: .inspector, .adminPlayers: .inspector, .leaderboard: .inspector,
            .seat: .popover, .watchingPill: .popover, .lobbyPlayers: .popover,
            .chatLine: .sheet,
        ]
        XCTAssertEqual(Set(expected.keys), Set(MacProfileEntry.allCases), "every place listed")
        for (entry, presentation) in expected {
            XCTAssertEqual(entry.presentation, presentation, "\(entry)")
        }
    }

    /// The views open the profile as their place's presentation says.
    func testThePlacesUseTheirPresentation() throws {
        for path in ["BABOnline/Views/MainRoom/PlayersWindow+macOS.swift", "BABOnline/Views/Stats/LeaderboardTable+macOS.swift",
                     "BABOnline/Views/Admin/AdminPlayersTable+macOS.swift"] {
            let view = try source(path)
            XCTAssertTrue(view.contains(".inspector(isPresented: $showsProfile)"), path)
            XCTAssertTrue(view.contains("MacProfileInspector(subject:"), path)
            XCTAssertFalse(view.contains(".profilePopover("), "\(path): the inspector, no popover")
        }
        let profile = try source("BABOnline/Views/Profile/PlayerProfileView.swift")
        XCTAssertTrue(profile.contains("PlayerProfileView(username: t.username, presentation: .popover)"), "the seat's and the pill's popover")
        XCTAssertTrue(profile.contains("presentation: MacProfileEntry.chatLine.presentation"), "the host's sheet")
        XCTAssertTrue(try source("BABOnline/Views/MainRoom/LobbyPlayersPopover+macOS.swift")
            .contains("presentation: MacProfileEntry.lobbyPlayers.presentation"))
        let form = try source("BABOnline/Views/Profile/PlayerProfileForm+macOS.swift")
        XCTAssertTrue(form.contains("PlayerProfileView(username: name, presentation: .inspector)"))
    }

    // MARK: Following the selection

    func testTheInspectorShowsAtOnceThenFollowsAfterTheSelectionSettles() {
        XCTAssertEqual(MacProfileInspectorRules.follow(shown: nil, subject: .player("kim")), .zero, "just opened: at once")
        XCTAssertEqual(MacProfileInspectorRules.follow(shown: nil, subject: .noSelection), .zero)
        XCTAssertNil(MacProfileInspectorRules.follow(shown: .player("kim"), subject: .player("kim")), "nothing changed")
        XCTAssertEqual(MacProfileInspectorRules.follow(shown: .player("kim"), subject: .player("hal")),
                       MacProfileInspectorRules.followDelay, "another row: once the selection settles")
        XCTAssertEqual(MacProfileInspectorRules.follow(shown: .player("kim"), subject: .noSelection), MacProfileInspectorRules.followDelay)
        XCTAssertEqual(MacProfileInspectorRules.follow(shown: .noSelection, subject: .noProfile("x")), MacProfileInspectorRules.followDelay)
        XCTAssertLessThanOrEqual(MacProfileInspectorRules.followDelay, .milliseconds(300), "it still feels immediate")
    }

    func testTheToggleWords() {
        XCTAssertEqual(MacProfileInspectorRules.toggleTitle(isPresented: false), "Show Profile")
        XCTAssertEqual(MacProfileInspectorRules.toggleTitle(isPresented: true), "Hide Profile")
        XCTAssertEqual(MacProfileInspectorRules.toggleHelp(isPresented: false), "Show the selected player's profile")
        XCTAssertEqual(MacProfileInspectorRules.toggleHelp(isPresented: true), "Hide the profile")
        let form = (try? source("BABOnline/Views/Profile/PlayerProfileForm+macOS.swift")) ?? ""
        XCTAssertTrue(form.contains("systemImage: \"sidebar.trailing\""), "the standard trailing inspector symbol")
        XCTAssertTrue(form.contains(".accessibilityIdentifier(\"profile.inspectorToggle\")"))
        XCTAssertTrue(form.contains(".inspectorColumnWidth(min: MacProfileLayout.inspectorMin"))
    }

    // MARK: Report and Block

    func testReportAndBlockOnlyForAnotherAccount() {
        XCTAssertTrue(ProfileSafetyRule.offersSafety(account: "kim", shown: "kim", me: "ivy"))
        XCTAssertFalse(ProfileSafetyRule.offersSafety(account: "ivy", shown: "ivy", me: "ivy"), "never my own name")
        XCTAssertFalse(ProfileSafetyRule.offersSafety(account: nil, shown: "kim", me: "ivy"), "no reply naming an account yet")
        XCTAssertFalse(ProfileSafetyRule.offersSafety(account: nil, shown: "🤖 Mike", me: "ivy"), "a bot: no account")
        XCTAssertTrue(ProfileSafetyRule.offersSafety(account: "kim", shown: "kim", me: ""), "signed out: anyone's")
        XCTAssertEqual(MacPlayerProfileForm.notFoundMessage("🤖 Mike"), "Bots don't have a profile.")
        XCTAssertEqual(MacPlayerProfileForm.notFoundMessage("zed"), "This player has no profile.")
    }

    // MARK: The views

    /// The page is the Mac's grouped Form from Settings > Account's sections, with the iOS page's
    /// identifiers; no felt, no iOS tiles, no card chrome.
    func testTheFormIsNativeAndSharesTheAccountPanesSections() throws {
        let form = try source("BABOnline/Views/Profile/PlayerProfileForm+macOS.swift")
        for piece in ["Form {", ".formStyle(.grouped)", "AccountPaneStatistics(load: load, scope: scope", "AccountPaneTournaments(history:",
                      "AccountPaneBadges(badges:", "ContentUnavailableView", "ViewThatFits(in: .horizontal)",
                      "\"profile.hero\"", "\"profile.name\"", "\"profile.report\"", "\"profile.block\"", "\"profile.close\"",
                      "\"profile.notFound\"", "\"profile.noSelection\"", "Text(\"Report\\u{2026}\")", "\"Block\\u{2026}\"",
                      ".keyboardShortcut(.cancelAction)"] {
            XCTAssertTrue(form.contains(piece), piece)
        }
        for felt in ["Theme.surface", "Theme.background", "Theme.buttonSecondary", "ProfileStatsSection", "ProfileBadgesSection",
                     "ProfileTournamentsSection", "RoundedRectangle", "ScrollView"] {
            XCTAssertFalse(form.contains(felt), "no \(felt): the Mac's own rows")
        }
        let pane = try source("BABOnline/Views/Settings/AccountPane+macOS.swift")
        XCTAssertTrue(pane.contains("AccountPaneStatistics(load: load, scope: scope, selectedScope: leaderboardState.scope)"),
                      "Settings > Account uses the same section")
        for shared in ["struct AccountPaneStatistics: View", "struct AccountPaneTournaments: View", "struct AccountPaneBadges: View"] {
            XCTAssertTrue(pane.contains(shared), shared)
            XCTAssertFalse(pane.contains("private " + shared), "\(shared) is shared")
        }
    }

    /// One state machine: the Mac's Form takes PlayerProfileView's numbers and actions; the
    /// requests, the stale guard and the alerts stay there. iOS's page is untouched.
    func testThePageKeepsPlayerProfileViewsRules() throws {
        let profile = try source("BABOnline/Views/Profile/PlayerProfileView.swift")
        for kept in ["profileState.viewed.flatMap { $0.requested == username ? $0 : nil }", "profileState.view(username, scope: leaderboardState.scope)",
                     "profileState.closeViewed(username)", "profileState.requestViewed(scope: s)", "SafetyAlertsModifier(reportTarget: $reportTarget",
                     ".alert(\"Block \\(name)?\"", "MacPlayerProfileForm(username: username", "ProfileSafetyRule.offersSafety("] {
            XCTAssertTrue(profile.contains(kept), kept)
        }
        XCTAssertFalse(try source("BABOnline/Views/Profile/PlayerProfileForm+macOS.swift").contains("profileState."),
                       "the Form asks nothing itself")
        XCTAssertTrue(profile.contains("#else\n        hosted(sheetBody)\n        #endif"), "iOS shows its sheet as before")
    }

    /// The windows still fit their lists beside the inspector: the Players window's default
    /// leaves the 520 pt list (title and search field) beside the inspector at its ideal width.
    func testThePlayersWindowHoldsTheListAndTheInspector() {
        XCTAssertGreaterThanOrEqual(PlayersWindowRules.defaultSize.width, 520 + MacProfileLayout.inspectorIdeal)
        XCTAssertLessThanOrEqual(MacProfileLayout.inspectorMin, MacProfileLayout.inspectorIdeal)
        XCTAssertLessThanOrEqual(MacProfileLayout.inspectorIdeal, MacProfileLayout.inspectorMax)
        // a chat line's sheet fits the smallest main window with its title bar
        XCTAssertLessThanOrEqual(MacProfileLayout.sheetSize.height, MacWindow.minSize.height - 60)
        XCTAssertLessThanOrEqual(MacProfileLayout.sheetSize.width, MacWindow.minSize.width)
    }
}
#endif
