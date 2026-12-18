import XCTest
import Combine
@testable import BAB_Online

/// Instant profiles (owner 2026-12-06: profile details "should feel instant: preloaded or
/// cached, loading only when something has changed"): ProfileState's memory cache shows a profile
/// seen before at once and checks it behind the page (stale-while-revalidate), an unchanged
/// answer redraws nothing, the invalidation triggers, the account change, and the prefetch's
/// limits against the server's 30 / 10 s getPlayerProfile budget.
@MainActor
final class ProfileCacheTests: XCTestCase {
    private func reply(_ name: String, games: Int, scope: String = "human", avatar: String? = nil) -> [String: Any] {
        var r: [String: Any] = ["success": true, "scope": scope,
                                "profile": ["username": name, "profilePic": 5, "stats": ["gamesPlayed": games]] as [String: Any]]
        if let avatar { r["avatarUrl"] = avatar }
        return r
    }

    private final class Clock { var t = Date(timeIntervalSince1970: 1_000_000) }

    private func state() -> (ProfileState, sent: () -> [String], clock: Clock) {
        let s = ProfileState()
        let clock = Clock()
        var sent: [String] = []
        s.now = { clock.t }
        s.sendOwn = { sent.append("own:\($0.rawValue)") }
        s.sendPlayer = { sent.append("\($0):\($1.rawValue)") }
        s.sendStockPic = { sent.append("stock:\($0)") }
        return (s, { sent }, clock)
    }

    /// Opened once, answered, closed: the second open shows the answer at once, not loading,
    /// asks again behind it, and takes the new numbers when they differ.
    func testACachedProfileShowsAtOnceAndIsRefreshed() {
        let (s, sent, _) = state()
        let v = UUID()
        XCTAssertNil(s.preview("kim"), "nothing known: the first open spins")
        s.view("kim", scope: .human, viewer: v)
        XCTAssertEqual(s.viewed(by: v)?.loads[.human]?.isLoading, true)
        s.applyPlayer(response: reply("kim", games: 42, avatar: "/avatar/kim?v=3"))
        s.closeViewed("kim", viewer: v)

        // the first frame of the next open (before onAppear) already has the page
        let first = s.preview("kim")
        XCTAssertEqual(first?.loads[.human]?.stats?.gamesPlayed, 42)
        XCTAssertEqual(first?.loads[.human]?.isLoading, false)
        XCTAssertEqual(first?.pictureKey, "/avatar/kim?v=3")

        let w = UUID()
        s.view("kim", scope: .human, viewer: w)
        XCTAssertEqual(s.viewed(by: w)?.username, "kim")
        XCTAssertEqual(s.viewed(by: w)?.loads[.human]?.stats?.gamesPlayed, 42, "shown at once")
        XCTAssertEqual(s.viewed(by: w)?.loads[.human]?.isLoading, false, "no spinner, no dimming")
        XCTAssertEqual(sent(), ["kim:human", "kim:human"], "and asked again behind it")

        s.applyPlayer(response: reply("kim", games: 43, avatar: "/avatar/kim?v=4"))
        XCTAssertEqual(s.viewed(by: w)?.loads[.human]?.stats?.gamesPlayed, 43, "the new answer replaces it")
        XCTAssertEqual(s.viewed(by: w)?.pictureKey, "/avatar/kim?v=4")
        XCTAssertEqual(s.cached("kim")?.stats[.human]?.gamesPlayed, 43)

        // a scope never asked still loads (nothing cached for it)
        s.requestViewed(scope: .bots, viewer: w)
        XCTAssertEqual(s.viewed(by: w)?.loads[.bots]?.isLoading, true)
    }

    /// The same answer again publishes nothing: no redraw of the open profile, and none of my own.
    func testAnUnchangedAnswerChangesNothing() {
        let (s, _, _) = state()
        let v = UUID()
        s.view("kim", scope: .human, viewer: v)
        s.applyPlayer(response: reply("kim", games: 42))
        s.closeViewed("kim", viewer: v)
        s.view("kim", scope: .human, viewer: v)
        let before = s.viewed(by: v)

        var publishes = 0
        let sub = s.objectWillChange.sink { publishes += 1 }
        s.applyPlayer(response: reply("kim", games: 42))
        XCTAssertEqual(publishes, 0, "an unchanged answer is no change")
        XCTAssertEqual(s.viewed(by: v), before)

        // my own profile likewise: the Settings sheet asked again with its numbers up
        s.requestOwn(username: "ivy", scope: .human)
        s.applyOwn(response: reply("ivy", games: 9))
        publishes = 0
        s.requestOwn(username: "ivy", scope: .human)
        XCTAssertEqual(s.ownLoads[.human]?.isLoading, false, "my numbers are not dimmed while checked")
        s.applyOwn(response: reply("ivy", games: 9))
        XCTAssertEqual(publishes, 0)
        sub.cancel()
    }

    /// A quiet check that fails keeps the cached page; "Player not found" is believed.
    func testAFailedCheckKeepsThePageAndPlayerNotFoundClearsIt() {
        let (s, _, _) = state()
        let v = UUID()
        s.view("kim", scope: .human, viewer: v)
        s.applyPlayer(response: reply("kim", games: 42))
        s.closeViewed("kim", viewer: v)

        s.view("kim", scope: .human, viewer: v)
        s.applyPlayer(response: ["success": false, "message": "Database error"])
        XCTAssertEqual(s.viewed(by: v)?.loads[.human]?.stats?.gamesPlayed, 42)
        XCTAssertNil(s.viewed(by: v)?.loads[.human]?.failure, "a failed check says nothing over the page")
        s.closeViewed("kim", viewer: v)

        // blocked from view, renamed or deleted since: the server's answer wins
        s.view("kim", scope: .human, viewer: v)
        s.applyPlayer(response: ["success": false, "message": ProfileState.playerNotFound])
        XCTAssertNil(s.viewed(by: v)?.username)
        XCTAssertNil(s.viewed(by: v)?.loads[.human]?.stats)
        XCTAssertEqual(s.viewed(by: v)?.loads[.human]?.failure?.message, ProfileState.playerNotFound)
        XCTAssertNil(s.cached("kim"), "the entry goes")
        XCTAssertNil(s.preview("kim"))
    }

    // MARK: Invalidation

    func testAGameEndMarksItsPlayersOldAndAnOpenProfileAsksAgain() {
        let (s, sent, clock) = state()
        s.requestOwn(username: "ivy", scope: .human)
        s.prefetch(["kim", "hal"], scope: .human)
        s.applyPlayer(response: reply("kim", games: 42))
        s.applyPlayer(response: reply("hal", games: 7))
        let v = UUID()
        s.view("kim", scope: .human, viewer: v)
        s.applyPlayer(response: reply("kim", games: 42))
        clock.t += 5
        XCTAssertEqual(s.prefetch(["kim", "hal"], scope: .human), [], "both fresh")

        let before = sent().count
        s.gameEnded(["playerStats": ["1": ["username": "kim"], "2": ["username": "🤖 Mary"],
                                     "3": ["username": "ivy"], "4": ["username": "🤖 Zach"]]])
        XCTAssertEqual(Array(sent().dropFirst(before)), ["kim:human"], "kim's open profile asks again, quietly")
        XCTAssertEqual(s.viewed(by: v)?.loads[.human]?.stats?.gamesPlayed, 42, "the page stays while it is checked")
        XCTAssertEqual(s.viewed(by: v)?.loads[.human]?.isLoading, false)
        s.applyPlayer(response: reply("kim", games: 43))
        XCTAssertEqual(s.viewed(by: v)?.loads[.human]?.stats?.gamesPlayed, 43)
        XCTAssertEqual(s.prefetch(["kim", "hal"], scope: .human), [], "hal was not at that table; kim was just answered")

        // a gameEnd naming nobody marks everyone
        s.gameEnded([:])
        XCTAssertEqual(s.prefetch(["hal"], scope: .human), ["hal"])
    }

    func testABadgeAndMyPictureChangeMakeMyEntryOld() {
        let (s, sent, _) = state()
        s.requestOwn(username: "ivy", scope: .human)
        s.applyOwn(response: reply("ivy", games: 9))
        s.prefetch(["ivy"], scope: .human)
        s.applyPlayer(response: reply("ivy", games: 9))
        XCTAssertEqual(s.prefetch(["ivy"], scope: .human), [])
        s.badgesAwarded()
        XCTAssertEqual(s.prefetch(["ivy"], scope: .human), ["ivy"], "a new badge: asked again")
        s.applyPlayer(response: reply("ivy", games: 9))

        s.chooseStockPic(12)
        s.applyStockPic(response: ["success": true, "profilePic": 12])
        XCTAssertNil(s.cached("ivy"), "my picture changed: the cached copy goes")
        XCTAssertEqual(s.preview("ivy")?.pictureKey, "12", "my own row shows my own answers, new picture")
        XCTAssertTrue(sent().contains("stock:12"))
    }

    /// An admin rename, merge or delete that went through (AdminState.call posts it) removes the
    /// names it touched from every ProfileState; one that failed or changes no profile does not.
    func testAdminRenameMergeAndDeleteForgetTheirNames() {
        let (s, _, _) = state()
        s.prefetch(["kim", "hal", "ora", "jon"], scope: .human)
        for (n, g) in [("kim", 1), ("hal", 2), ("ora", 3), ("jon", 4)] { s.applyPlayer(response: reply(n, games: g)) }

        XCTAssertEqual(ProfileCacheNotice.names(.renameAccount, ["username": "kim", "newName": "kimberly"]), ["kim", "kimberly"])
        XCTAssertEqual(ProfileCacheNotice.names(.applyMerge, ["target": "hal", "sources": ["hal2", "ora"]]), ["hal", "hal2", "ora"])
        XCTAssertEqual(ProfileCacheNotice.names(.deleteAccount, ["username": "jon"]), ["jon"])
        XCTAssertNil(ProfileCacheNotice.names(.listPlayers, [:]))

        ProfileCacheNotice.post(.renameAccount, ["username": "kim", "newName": "kimberly"])
        XCTAssertNil(s.cached("kim"))
        XCTAssertNotNil(s.cached("hal"))
        ProfileCacheNotice.post(.applyMerge, ["target": "hal", "sources": ["ora"]])
        XCTAssertNil(s.cached("hal"))
        XCTAssertNil(s.cached("ora"))
        ProfileCacheNotice.post(.deleteAccount, ["username": "jon"])
        XCTAssertNil(s.cached("jon"))
        XCTAssertTrue(s.cache.isEmpty)
        let admin = try? String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("BABOnline/State/AdminState.swift"), encoding: .utf8)
        XCTAssertTrue(admin?.contains("if res.ok { ProfileCacheNotice.post(action, args) }") == true, "posted only for an answer that worked")
    }

    func testAnEntryPastItsMaximumAgeIsNotShown() {
        let (s, _, clock) = state()
        s.prefetch(["kim"], scope: .human)
        s.applyPlayer(response: reply("kim", games: 42))
        clock.t += ProfileState.maxAge - 1
        XCTAssertNotNil(s.preview("kim"))
        clock.t += 2
        XCTAssertNil(s.preview("kim"), "too old to show")
        let v = UUID()
        s.view("kim", scope: .human, viewer: v)
        XCTAssertEqual(s.viewed(by: v)?.loads[.human]?.isLoading, true, "spins as a first open")
    }

    // MARK: Account change

    func testSignOutAndAnotherAccountClearTheCache() {
        let (s, _, _) = state()
        s.prefetch(["kim"], scope: .human)
        s.applyPlayer(response: reply("kim", games: 42))
        s.clearCache()
        XCTAssertNil(s.preview("kim"))

        // the app's wiring: AppGraph clears its ProfileState whenever the signed-in name changes
        let graph = AppGraph()
        graph.profileState.sendPlayer = { _, _ in }
        graph.authState.username = "ivy"
        graph.profileState.prefetch(["kim"], scope: .human)
        graph.profileState.applyPlayer(response: reply("kim", games: 42))
        XCTAssertNotNil(graph.profileState.cached("kim"))
        graph.authState.username = ""  // signed out
        XCTAssertNil(graph.profileState.cached("kim"), "sign-out clears it")
        graph.authState.username = "ivy"
        graph.profileState.prefetch(["kim"], scope: .human)
        graph.profileState.applyPlayer(response: reply("kim", games: 42))
        graph.authState.username = "hal"  // another account, no sign-out between
        XCTAssertNil(graph.profileState.cached("kim"))
    }

    // MARK: Prefetch limits

    func testPrefetchStaysInsideItsLimits() {
        let (s, sent, clock) = state()
        let names = (1...30).map { "p\($0)" }
        let first = s.prefetch(names + ["🤖 Mary", ""], scope: .human)
        XCTAssertEqual(first.count, ProfileState.prefetchMax, "a few at a time")
        XCTAssertEqual(first, Array(names.prefix(ProfileState.prefetchMax)), "the first rows")
        XCTAssertEqual(s.prefetch(names.prefix(8).map { $0 }, scope: .human), [], "waiting ones are not asked twice")

        // the budget: at most prefetchBudget requests of any kind in the window
        let second = s.prefetch(Array(names.dropFirst(8)), scope: .human)
        XCTAssertEqual(first.count + second.count, ProfileState.prefetchBudget)
        XCTAssertEqual(s.prefetch(Array(names.dropFirst(20)), scope: .human), [], "budget spent")
        XCTAssertLessThan(ProfileState.prefetchBudget, 30, "well under the server's 30 / 10 s")
        // an open is never held back by it
        let v = UUID()
        s.view("someone", scope: .human, viewer: v)
        XCTAssertEqual(sent().last, "someone:human")

        // the window moves on
        clock.t += ProfileState.budgetWindow + 0.1
        XCTAssertEqual(s.prefetch(Array(names.dropFirst(20)), scope: .human).count, ProfileState.prefetchMax)
        XCTAssertFalse(sent().contains { $0.hasPrefix("🤖") }, "never a bot")

        // fresh answers are not asked again until freshFor has passed
        s.applyPlayer(response: reply("p1", games: 1))
        clock.t += 1
        XCTAssertEqual(s.prefetch(["p1"], scope: .human), [])
        clock.t += ProfileState.freshFor
        XCTAssertEqual(s.prefetch(["p1"], scope: .human), ["p1"])
        XCTAssertEqual(s.prefetch(["p1"], scope: .bots), ["p1"], "per scope")
    }

    /// A click on a row whose prefetch is still on its way sends nothing more: the prefetch's
    /// answer fills the profile.
    func testAnOpenTakesOverAPrefetchOnItsWay() {
        let (s, sent, _) = state()
        s.prefetch(["kim"], scope: .human)
        let v = UUID()
        s.view("kim", scope: .human, viewer: v)
        XCTAssertEqual(sent(), ["kim:human"], "one request")
        XCTAssertEqual(s.viewed(by: v)?.loads[.human]?.isLoading, true)
        s.applyPlayer(response: reply("kim", games: 42))
        XCTAssertEqual(s.viewed(by: v)?.loads[.human]?.stats?.gamesPlayed, 42)
        XCTAssertEqual(s.viewed(by: v)?.loads[.human]?.isLoading, false)
    }

    /// The Players list prefetches as it appears and as people come online, on both platforms,
    /// and the Mac's rows on hover (read from the checkout).
    func testTheListsPrefetch() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let sheet = try String(contentsOf: root.appendingPathComponent("BABOnline/Views/MainRoom/PlayersSheet.swift"), encoding: .utf8)
        XCTAssertEqual(sheet.components(separatedBy: "profileState.prefetch(").count - 1, 2)
        let window = try String(contentsOf: root.appendingPathComponent("BABOnline/Views/MainRoom/PlayersWindow+macOS.swift"), encoding: .utf8)
        XCTAssertEqual(window.components(separatedBy: "profileState.prefetch(").count - 1, 3, "open, joiners, hover")
        XCTAssertTrue(window.contains(".onHover { inside in if inside { hover(row.username) } }"))
        let view = try String(contentsOf: root.appendingPathComponent("BABOnline/Views/Profile/PlayerProfileView.swift"), encoding: .utf8)
        XCTAssertTrue(view.contains("profileState.preview(username)"), "the first frame reads the cache")
    }
}
