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
            // the Players window's is a MacTray (its List slid left beside `.inspector`, 2026-12-06)
            XCTAssertTrue(view.contains(".inspector(isPresented: $showsProfile)") || view.contains(".macTray(isPresented: $showsProfile"), path)
            XCTAssertTrue(view.contains("MacProfileInspector(subject:"), path)
            XCTAssertFalse(view.contains(".profilePopover("), "\(path): the inspector, no popover")
        }
        let profile = try source("BABOnline/Views/Profile/PlayerProfileView.swift")
        XCTAssertTrue(profile.contains("PlayerProfileView(username: t.username, presentation: entry.presentation, showsScopePicker: entry.showsScopePicker)"),
                      "the seat's and the pill's popover, by their entry")
        XCTAssertTrue(profile.contains("presentation: MacProfileEntry.chatLine.presentation"), "the host's sheet")
        XCTAssertTrue(try source("BABOnline/Views/MainRoom/LobbyPlayersPopover+macOS.swift")
            .contains("presentation: MacProfileEntry.lobbyPlayers.presentation"))
        XCTAssertTrue(try source("BABOnline/Views/Game/SeatProfilePopover+macOS.swift").contains("entry: spot.entry"), "a seat")
        XCTAssertTrue(try source("BABOnline/Views/Game/GameContainerView.swift").contains("entry: .watchingPill"), "the watching pill")
        XCTAssertEqual(SeatProfileSpot.watchingPill.entry, .watchingPill)
        XCTAssertEqual(SeatProfileSpot.seat(.left).entry, .seat)
        XCTAssertEqual(SeatProfileSpot.pane.entry, .seat)
        let form = try source("BABOnline/Views/Profile/PlayerProfileForm+macOS.swift")
        XCTAssertTrue(form.contains("PlayerProfileView(username: name, presentation: entry.presentation, showsScopePicker: entry.showsScopePicker,"))
        XCTAssertTrue(form.contains("feedbackId: feedbackId)"), "the inspector's answers under its own stable id")
        // the iOS sheets the Mac never shows open no Mac popover of their own any more
        for path in ["BABOnline/Views/MainRoom/PlayersSheet.swift", "BABOnline/Views/MainRoom/LeaderboardView.swift"] {
            XCTAssertFalse(try source(path).contains(".profilePopover("), path)
        }
    }

    /// One scope picker per window: the Stats window's toolbar has it, so its inspector's
    /// Statistics section names the scope instead; everywhere else the section has its own.
    func testTheLeaderboardsInspectorLeavesTheScopeToTheToolbar() throws {
        for entry in MacProfileEntry.allCases {
            XCTAssertEqual(entry.showsScopePicker, entry != .leaderboard, "\(entry)")
        }
        XCTAssertEqual(AccountPaneStatistics.header(scope: .bots), "Statistics \u{00B7} Bot games")
        let pane = try source("BABOnline/Views/Settings/AccountPane+macOS.swift")
        XCTAssertTrue(pane.contains("if showsPicker {"))
        XCTAssertTrue(pane.contains("\"profile.scopeHeader\""))
    }

    // MARK: Who shows a report / block answer

    /// Only a sheet covers its window and is counted (an inspector sits beside its list, a
    /// popover is its own small window), and an answer goes only where the action started: a
    /// profile that asked shows it alone; with nobody asking, a covering sheet shows it as on iOS
    /// and the surfaces wait while one is up; an inspector or a popover never shows another
    /// surface's answer.
    func testTheAnswerShowsWhereTheActionStarted() {
        let inspector = UUID(), popover = UUID(), sheet = UUID(), other = UUID()
        // nobody asked (a chat line's Block, the table's seat menu)
        XCTAssertFalse(ProfileSheets.profileShowsFeedback(viewer: inspector, modal: false, owner: nil), "not in an inspector")
        XCTAssertFalse(ProfileSheets.profileShowsFeedback(viewer: popover, modal: false, owner: nil), "not in a popover")
        XCTAssertTrue(ProfileSheets.profileShowsFeedback(viewer: sheet, modal: true, owner: nil), "a covering sheet, as on iOS")
        XCTAssertTrue(ProfileSheets.surfaceShowsFeedback(isUp: false, owner: nil), "the surface itself")
        XCTAssertFalse(ProfileSheets.surfaceShowsFeedback(isUp: true, owner: nil), "a covering profile is up: it waits")
        // the inspector asked
        XCTAssertTrue(ProfileSheets.profileShowsFeedback(viewer: inspector, modal: false, owner: inspector))
        XCTAssertFalse(ProfileSheets.profileShowsFeedback(viewer: sheet, modal: true, owner: inspector), "one answer, one alert")
        XCTAssertTrue(ProfileSheets.profileShowsFeedback(viewer: popover, modal: false, owner: popover), "a popover's own action")
        XCTAssertFalse(ProfileSheets.profileShowsFeedback(viewer: other, modal: false, owner: inspector), "a second inspector: no")
        XCTAssertFalse(ProfileSheets.surfaceShowsFeedback(isUp: false, owner: inspector), "another window's chat: no")

        let sheets = ProfileSheets()
        sheets.opened(sheet)
        sheets.claimFeedback(inspector)
        XCTAssertEqual(sheets.feedbackOwner, inspector)
        sheets.screenChanged()
        XCTAssertEqual(sheets.feedbackOwner, inspector, "an inspector's window did not change with the screen")
        XCTAssertFalse(sheets.isUp)
        sheets.releaseFeedback(other)
        XCTAssertEqual(sheets.feedbackOwner, inspector, "only the owner releases")
        sheets.releaseFeedback(inspector)
        XCTAssertNil(sheets.feedbackOwner)
        sheets.opened(sheet)
        sheets.claimFeedback(sheet)
        sheets.screenChanged()
        XCTAssertNil(sheets.feedbackOwner, "a covering sheet of the old screen asks for nothing any more")
        sheets.opened(sheet)
        sheets.claimFeedback(sheet)
        sheets.closed(sheet)
        XCTAssertNil(sheets.feedbackOwner, "a profile that closed asks for nothing")
        // every emit is its own action: an old claim whose answer never came stops holding the next
        sheets.claimFeedback(inspector)
        sheets.actionSent()
        XCTAssertNil(sheets.feedbackOwner, "a chat line's report after it is the chat's")
        XCTAssertTrue(ProfileSheets.surfaceShowsFeedback(isUp: sheets.isUp, owner: sheets.feedbackOwner))
    }

    /// SafetyEmitter clears the claim on every emit (Mac only), and a profile claims right after
    /// its own emit.
    func testEveryEmitClearsTheClaimAndTheProfileClaimsAfterIt() throws {
        let sheets = ProfileSheets.shared
        let id = UUID()
        sheets.claimFeedback(id)
        SafetyEmitter.blockUser(username: "nobody-\(id.uuidString.prefix(4))")
        XCTAssertNil(sheets.feedbackOwner, "a block from anywhere ends the old claim")
        sheets.claimFeedback(id)
        SafetyEmitter.reportUser(username: "nobody", reason: "test")
        XCTAssertNil(sheets.feedbackOwner)
        sheets.claimFeedback(id)
        SafetyEmitter.unblockUser(username: "nobody")
        XCTAssertNil(sheets.feedbackOwner)
        let emitter = try source("BABOnline/Networking/Emitters/SafetyEmitter.swift")
        XCTAssertTrue(emitter.contains("ProfileSheets.shared.actionSent()"))
    }

    /// The views apply it: the inspector is not counted, each profile claims its own answer.
    func testTheProfileClaimsItsAnswerAndAnInspectorIsNotCounted() throws {
        let profile = try source("BABOnline/Views/Profile/PlayerProfileView.swift")
        for piece in ["if coversSurface { ProfileSheets.shared.opened(sheetId) }", "presentation == .sheet",
                      "ProfileSheets.profileShowsFeedback(viewer: answerId, modal: coversSurface,", "onReportSent: claimFeedback",
                      "SafetyEmitter.blockUser(username: name)\n                    claimFeedback()",
                      "SafetyEmitter.unblockUser(username: name)\n                                     claimFeedback()",
                      "ProfileSheets.shared.releaseFeedback(sheetId)", ".onChange(of: leaderboardState.scope) { _, s in"] {
            XCTAssertTrue(profile.contains(piece), piece)
        }
        let menus = try source("BABOnline/Views/Components/SafetyMenus.swift")
        XCTAssertTrue(menus.contains("ProfileSheets.surfaceShowsFeedback(isUp: profileSheets.isUp, owner: profileSheets.feedbackOwner)"))
        XCTAssertTrue(menus.contains("onReportSent?()"))
    }

    // MARK: The windows' menu command and VoiceOver

    func testEachInspectorAnswersViewShowInspectorAndSaysWhatOpened() throws {
        for path in ["BABOnline/Views/MainRoom/PlayersWindow+macOS.swift", "BABOnline/Views/Stats/StatsWindow+macOS.swift",
                     "BABOnline/Views/Admin/AdminWindow+macOS.swift"] {
            XCTAssertTrue(try source(path).contains(".macCommands(inspector: InspectorCommand(isOpen: showsProfile"), path)
        }
        for path in ["BABOnline/Views/MainRoom/PlayersWindow+macOS.swift", "BABOnline/Views/Stats/LeaderboardTable+macOS.swift",
                     "BABOnline/Views/Admin/AdminPlayersTable+macOS.swift"] {
            XCTAssertTrue(try source(path).contains("MacProfileInspectorRules.announceOpening("), path)
        }
        XCTAssertEqual(MacProfileInspectorRules.openingAnnouncement("kim"), "kim's profile")
        // the item's words are the toolbar toggle's: Show Profile / Hide Profile, never the chat's
        func title(_ open: Bool) -> String {
            CommandsEnablement.of(.init(app: nil, canSendMainRoomActions: true, lobby: nil, table: nil,
                                        inspector: InspectorCommand(isOpen: open, titles: MacProfileInspectorRules.menuTitles, toggle: {}),
                                        voiceActive: false, muted: true, editingText: false, zoomCeiling: .automatic)).inspectorTitle
        }
        XCTAssertEqual(title(false), "Show Profile")
        XCTAssertEqual(title(true), "Hide Profile")
        for path in ["BABOnline/Views/MainRoom/PlayersWindow+macOS.swift", "BABOnline/Views/Stats/StatsWindow+macOS.swift",
                     "BABOnline/Views/Admin/AdminWindow+macOS.swift"] {
            XCTAssertTrue(try source(path).contains("titles: MacProfileInspectorRules.menuTitles"), path)
        }
        // the Players window's toggle sits directly before the system search field (macOS keeps
        // that field last; the UI test measures it), and its list keeps room beside the inspector
        let players = try source("BABOnline/Views/MainRoom/PlayersWindow+macOS.swift")
        XCTAssertTrue(players.contains("ToolbarItem(placement: .primaryAction) { MacProfileInspectorToggle(isPresented: $showsProfile) }"))
        XCTAssertTrue(players.contains(".searchable(text: text, placement: .toolbar"))
        XCTAssertGreaterThanOrEqual(PlayersWindowRules.minSize.width - MacProfileLayout.inspectorIdeal, 260,
                                    "the smallest window's list beside the inspector at its ideal")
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
        // Show after Hide: the inspector appears on "No Selection", then the set-aside row comes
        // back; that player shows at once, never after the follow delay
        XCTAssertEqual(MacProfileInspectorRules.follow(shown: .noSelection, subject: .player("kim")), .zero)
        XCTAssertLessThanOrEqual(MacProfileInspectorRules.followDelay, .milliseconds(300), "it still feels immediate")
    }

    // MARK: A single click opens it (owner 2026-12-05)

    func testASingleClickOpensAClosedInspectorOnAPlayersRow() {
        XCTAssertEqual(MacProfileInspectorRules.opensOnSelect(.player("kim"), isOpen: false), "kim", "a click on a player's row opens it")
        XCTAssertNil(MacProfileInspectorRules.opensOnSelect(.player("kim"), isOpen: true), "an open inspector only follows")
        XCTAssertNil(MacProfileInspectorRules.opensOnSelect(.noSelection, isOpen: false), "no row: nothing opens")
        XCTAssertNil(MacProfileInspectorRules.opensOnSelect(.noProfile(LeaderboardRowMenu.populationNoProfile), isOpen: false),
                     "the population row opens nothing")
        XCTAssertNil(MacProfileInspectorRules.opensOnSelect(.noProfile(AdminPlayerMenu.tombstoneNoProfile), isOpen: false),
                     "a merged or held name opens nothing")
        // what each window's selection gives
        XCTAssertEqual(MacProfileInspectorRules.opensOnSelect(LeaderboardRowMenu.inspected(selection: "kim"), isOpen: false), "kim")
        XCTAssertNil(MacProfileInspectorRules.opensOnSelect(LeaderboardRowMenu.inspected(selection: LeaderboardEntry.populationId), isOpen: false))
        XCTAssertNil(MacProfileInspectorRules.opensOnSelect(LeaderboardRowMenu.inspected(selection: nil), isOpen: false))
    }

    /// Hide sets the selection aside, so a click on the same row opens it again; Show with nothing
    /// selected brings the set-aside row back.
    func testClosingSetsTheSelectionAsideAndShowBringsItBack() {
        var s: (selection: String?, aside: String?) = ("kim", nil)
        s = MacProfileInspectorRules.selection(s.selection, aside: s.aside, isOpen: false)
        XCTAssertNil(s.selection, "Hide clears the selection, so a click on kim changes it again")
        XCTAssertEqual(s.aside, "kim")
        // Show Profile (the toggle, View > Show Profile) with nothing selected: kim again
        let shown = MacProfileInspectorRules.selection(s.selection, aside: s.aside, isOpen: true)
        XCTAssertEqual(shown.selection, "kim")
        XCTAssertNil(shown.aside)
        // a click on hal while hidden opens hal, never the set-aside kim
        let clicked = MacProfileInspectorRules.selection("hal", aside: s.aside, isOpen: true)
        XCTAssertEqual(clicked.selection, "hal")
        XCTAssertNil(clicked.aside)
        // hiding with nothing selected keeps what was set aside
        XCTAssertEqual(MacProfileInspectorRules.selection(String?.none, aside: "kim", isOpen: false).aside, "kim")
        XCTAssertNil(MacProfileInspectorRules.selection(String?.none, aside: nil, isOpen: true).selection)
    }

    /// The three windows with a profile inspector open it on a click and set the selection aside
    /// when it closes.
    func testEveryInspectorWindowOpensOnAClick() throws {
        for path in ["BABOnline/Views/MainRoom/PlayersWindow+macOS.swift", "BABOnline/Views/Stats/LeaderboardTable+macOS.swift",
                     "BABOnline/Views/Admin/AdminPlayersTable+macOS.swift"] {
            let file = try source(path)
            XCTAssertTrue(file.contains(".onChange(of: selection)"), "\(path) watches the selection")
            XCTAssertTrue(file.contains("MacProfileInspectorRules.opensOnSelect("), "\(path) opens on a click")
            XCTAssertTrue(file.contains("MacProfileInspectorRules.selection(selection, aside: selectionAside, isOpen: open)"),
                          "\(path) sets the selection aside on Hide")
            XCTAssertTrue(file.contains("primaryAction:"), "\(path) keeps the double click and Return")
        }
    }

    func testTheToggleWords() {
        XCTAssertEqual(MacProfileInspectorRules.toggleTitle(isPresented: false), "Show Profile")
        XCTAssertEqual(MacProfileInspectorRules.toggleTitle(isPresented: true), "Hide Profile")
        XCTAssertEqual(MacProfileInspectorRules.toggleHelp(isPresented: false), "Show the profile")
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
        for kept in ["profileState.viewed(by: sheetId).flatMap { $0.requested == username ? $0 : nil }",
                     "profileState.view(username, scope: leaderboardState.scope, viewer: sheetId)",
                     "profileState.closeViewed(username, viewer: sheetId)", "profileState.requestViewed(scope: s, viewer: sheetId)",
                     "SafetyAlertsModifier(reportTarget: $reportTarget",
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
