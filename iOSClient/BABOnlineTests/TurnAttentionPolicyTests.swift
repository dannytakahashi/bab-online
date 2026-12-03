import XCTest
@testable import BAB_Online

/// My turn while the app is not in front (Mac PR4, plan §3.8): TurnAttentionPolicy decides the
/// Dock bounce (its setting), the badge "!" (always while inactive) and the opt-in notification;
/// TurnAttention acts on it and clears all three when the app activates. And MacSettings, the
/// Settings window's preferences: their defaults and that they persist.
@MainActor
final class TurnAttentionPolicyTests: XCTestCase {
    typealias P = TurnAttentionPolicy

    // MARK: The policy

    func testTheDecisionTable() {
        let all = P.Settings(bounces: true, notifies: true)
        let quiet = P.Settings(bounces: false, notifies: false)
        // in front: nothing, whatever the settings
        XCTAssertEqual(P.decide(isNewTurn: true, isActive: true, settings: all), .none)
        // the same turn seen open again: nothing
        XCTAssertEqual(P.decide(isNewTurn: false, isActive: false, settings: all), .none)
        // not in front, a new turn
        XCTAssertEqual(P.decide(isNewTurn: true, isActive: false, settings: all),
                       P.Decision(bounce: true, badge: true, notify: true))
        XCTAssertEqual(P.decide(isNewTurn: true, isActive: false, settings: P.Settings()),
                       P.Decision(bounce: true, badge: true, notify: false), "the defaults: bounce on, notify off")
        XCTAssertEqual(P.decide(isNewTurn: true, isActive: false, settings: quiet),
                       P.Decision(bounce: false, badge: true, notify: false), "the badge is shown with the bounce off")
        XCTAssertEqual(P.decide(isNewTurn: true, isActive: false, settings: P.Settings(bounces: false, notifies: true)),
                       P.Decision(bounce: false, badge: true, notify: true))
    }

    func testTheWords() {
        XCTAssertEqual(P.notificationTitle(.bid), "Your turn to bid")
        XCTAssertEqual(P.notificationTitle(.play), "Your turn to play")
        XCTAssertEqual(P.badgeLabel, "!")
    }

    // MARK: TurnAttention

    @MainActor
    final class Recorder {
        var active = false
        var nextId = 0
        var requests: [Int] = []
        var cancels: [Int] = []
        var badges: [Bool] = []
        var notified: [TurnAction] = []
        var clears = 0
        var settings = P.Settings()

        var output: TurnAttention.Output {
            TurnAttention.Output(isActive: { self.active },
                                 request: { self.nextId += 1; self.requests.append(self.nextId); return self.nextId },
                                 cancel: { self.cancels.append($0) },
                                 setBadge: { self.badges.append($0) },
                                 notify: { self.notified.append($0) },
                                 clearNotifications: { self.clears += 1 })
        }

        func attention() -> TurnAttention { TurnAttention(output: output, settings: { self.settings }) }
    }

    private func cue(_ trick: Int, _ action: TurnAction = .play) -> TurnCue {
        TurnCue(gameId: "g", dealSeq: 1, action: action, trick: trick)
    }

    func testTheBadgeShowsUntilTheAppActivatesAndTheBounceFollowsItsSetting() {
        let r = Recorder()
        let t = r.attention()
        t.turnOpened(cue(0, .bid))
        XCTAssertEqual(r.requests, [1], "bounced (default on)")
        XCTAssertEqual(r.badges, [true])
        XCTAssertEqual(r.notified, [], "notifications are opt-in")
        t.turnOpened(cue(1))
        XCTAssertEqual(r.badges, [true], "the badge is set once while it shows")
        XCTAssertEqual(r.cancels, [1], "a newer turn's bounce replaces the older")
        t.appActivated()
        XCTAssertEqual(r.badges, [true, false], "cleared when the app comes to the front")
        XCTAssertEqual(r.cancels, [1, 2])
        XCTAssertEqual(r.clears, 0, "nothing was posted, nothing to take back")

        r.settings.bounces = false
        t.turnOpened(cue(2))
        XCTAssertEqual(r.requests, [1, 2], "the bounce off: no request")
        XCTAssertEqual(r.badges, [true, false, true], "the badge still shows")
        t.appActivated()
        XCTAssertEqual(r.badges, [true, false, true, false])
        XCTAssertEqual(r.cancels, [1, 2], "no bounce to cancel")
    }

    func testTheOptInNotificationSaysBidOrPlayAndIsTakenBackOnActivation() {
        let r = Recorder()
        r.settings = P.Settings(bounces: true, notifies: true)
        let t = r.attention()
        t.turnOpened(cue(0, .bid))
        t.turnOpened(cue(0, .bid))
        t.turnOpened(cue(3, .play))
        XCTAssertEqual(r.notified, [.bid, .play], "one per turn, the same turn once")
        t.appActivated()
        XCTAssertEqual(r.clears, 1)
        t.appActivated()
        XCTAssertEqual(r.clears, 1, "nothing more to clear")
    }

    func testInFrontNothingAtAll() {
        let r = Recorder()
        r.active = true
        r.settings = P.Settings(bounces: true, notifies: true)
        let t = r.attention()
        t.turnOpened(cue(0, .bid))
        XCTAssertEqual(r.requests, [])
        XCTAssertEqual(r.badges, [])
        XCTAssertEqual(r.notified, [])
        t.appActivated()
        XCTAssertEqual(r.badges, [], "no badge to clear")
    }

    // MARK: MacSettings

    private func suite() throws -> (UserDefaults, String) {
        let name = "TurnAttentionPolicyTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return (defaults, name)
    }

    func testTheSettingsDefaults() throws {
        let (defaults, _) = try suite()
        let s = MacSettings(defaults: defaults)
        XCTAssertTrue(s.playsSoundsWhenInactive, "table sounds while another app is in front: on")
        XCTAssertTrue(s.bouncesOnTurn, "the Dock bounce: on")
        XCTAssertFalse(s.notifiesOnTurn, "notifications: off until asked for")
        XCTAssertTrue(s.hoverLifts, "the hover raise: on")
        XCTAssertEqual(s.activationPolicy, HandNode.ActivationPolicy.platformDefault, "the platform's default")
        XCTAssertEqual(s.turnAttention, P.Settings(bounces: true, notifies: false))
        XCTAssertNil(defaults.object(forKey: MacSettings.Key.bouncesOnTurn), "reading writes nothing")
    }

    func testTheSettingsPersistAndAreTheKeysTheirReadersUse() throws {
        let (defaults, _) = try suite()
        let s = MacSettings(defaults: defaults)
        s.playsSoundsWhenInactive = false
        s.bouncesOnTurn = false
        s.notifiesOnTurn = true
        s.hoverLifts = false
        s.activationPolicy = .clickPlays
        let again = MacSettings(defaults: defaults)
        XCTAssertFalse(again.playsSoundsWhenInactive)
        XCTAssertFalse(again.bouncesOnTurn)
        XCTAssertTrue(again.notifiesOnTurn)
        XCTAssertFalse(again.hoverLifts)
        XCTAssertEqual(again.activationPolicy, .clickPlays)
        // HandNode reads the same keys
        XCTAssertEqual(HandNode.ActivationPolicy.stored(in: defaults), .clickPlays)
        XCTAssertFalse(HandNode.storedHoverLifts(in: defaults))
        again.activationPolicy = .liftThenConfirm
        again.hoverLifts = true
        XCTAssertEqual(HandNode.ActivationPolicy.stored(in: defaults), .liftThenConfirm)
        XCTAssertTrue(HandNode.storedHoverLifts(in: defaults))
        XCTAssertEqual(defaults.string(forKey: "cardActivation"), "liftThenConfirm", "PR3's stored preference")
    }

    func testTurningNotificationsOnAsksAndARefusalTurnsItBackOff() async throws {
        let (defaults, _) = try suite()
        let s = MacSettings(defaults: defaults)
        var asked = 0
        let refused = await s.enableTurnNotifications { asked += 1; return false }
        XCTAssertFalse(refused)
        XCTAssertFalse(s.notifiesOnTurn)
        let granted = await s.enableTurnNotifications { asked += 1; return true }
        XCTAssertTrue(granted)
        XCTAssertTrue(s.notifiesOnTurn)
        XCTAssertEqual(asked, 2)
        XCTAssertTrue(MacSettings(defaults: defaults).notifiesOnTurn, "kept")
    }
}
