import Foundation

/// What my turn asks of the user while the app is not in front (plan §3.8): the Dock icon's
/// bounce (Settings > Notifications "Bounce the Dock icon when the game needs me", default on), a Dock
/// badge "!" until the app is activated (always: it is quiet, and gone the moment the app is in
/// front), and, opted in ("Notify me when the game needs me", default off), a "Your turn to
/// bid" / "Your turn to play" notification. The Mac's other needs (`AttentionNeed`) follow the
/// same rules with their own words. In front: nothing (the table's own chime and the hand say it).
/// Pure.
enum TurnAttentionPolicy {
    /// The user's choices (MacSettings).
    struct Settings: Equatable {
        var bounces = true
        var notifies = false
    }

    /// What one turn's opening does.
    struct Decision: Equatable {
        var bounce = false
        var badge = false
        var notify = false

        static let none = Decision()
    }

    /// `isNewTurn`: this turn was not seen open before (a snapshot or a resync showing the same
    /// turn again asks nothing more); `isActive`: the app is in front.
    static func decide(isNewTurn: Bool, isActive: Bool, settings: Settings) -> Decision {
        guard isNewTurn, !isActive else { return .none }
        return Decision(bounce: settings.bounces, badge: true, notify: settings.notifies)
    }

    /// The Dock badge while my turn waits.
    static let badgeLabel = "!"

    /// The notification's words.
    static func notificationTitle(_ action: TurnAction) -> String {
        switch action {
        case .bid: return "Your turn to bid"
        case .play: return "Your turn to play"
        }
    }

    /// The words of the other moments that need me (Mac, audit item 4, 2026-12-04): my draw for
    /// the deal at a game's start, a tournament table formed for me, my draw in a Cut for a buck
    /// round; and, once a bot took my seat, what is happening.
    static let drawTitle = "Draw a card: your game is starting"
    static let tableTitle = "Your tournament table is ready"
    static let cutTitle = "Cut for a buck: your draw"
    static let botPlayingTitle = "A bot is playing for you."
}

/// What needs me while the app is not in front: the key that the bounce, the badge and the
/// notification stand for (TurnAttention asks once per need, and a need that closes without me
/// takes them back). My bid or play turn (its TurnCue); my game's start (a tournament table
/// formed for me, then my draw for the deal: one need per game); my draw in a Cut for a buck
/// round (the gather counts as round 1's).
enum AttentionNeed: Hashable {
    case turn(TurnCue)
    case start(gameId: String)
    case cut(tournamentId: String, round: Int)
}

/// The user's attention when my turn opens while the app is not in front (Mac PR3: the Dock
/// icon bounces once, `NSApp.requestUserAttention(.informationalRequest)`, and the request is
/// cancelled when the app becomes active; Mac PR4: the Dock badge and the opt-in notification,
/// both cleared on activation, and the bounce's setting; `TurnAttentionPolicy`). The seam is the
/// platform's (`TurnAttention+macOS`; iOS has the turn's haptic and sound, and its output does
/// nothing). ActionCoordinator calls `turnOpened` on the reducer's `.haptic(.myTurn)`, the live
/// edge into my own choice (never a snapshot, a catch-up, a watcher or a spectator). On the Mac,
/// `GameAttentionWatcher` (audit item 4) also opens my game's start and my Cut for a buck draw
/// (`needOpened`), takes the attention back when a need closes without me (`needClosed`), and
/// says when a bot took my seat (`botPlaysForMe`).
@MainActor
final class TurnAttention {
    /// What the platform does: whether the app is in front, a bounce request (its id; nil: none
    /// made), its cancel, the Dock badge on or off, a notification for the turn and the removal
    /// of the ones delivered.
    struct Output {
        var isActive: @MainActor () -> Bool
        var request: @MainActor () -> Int?
        var cancel: @MainActor (Int) -> Void
        var setBadge: @MainActor (Bool) -> Void
        var notify: @MainActor (TurnAction) -> Void
        var clearNotifications: @MainActor () -> Void
        /// A notification with these words (the other needs, and the bot's notice).
        var post: @MainActor (String) -> Void

        init(isActive: @escaping @MainActor () -> Bool,
             request: @escaping @MainActor () -> Int?,
             cancel: @escaping @MainActor (Int) -> Void,
             setBadge: @escaping @MainActor (Bool) -> Void = { _ in },
             notify: @escaping @MainActor (TurnAction) -> Void = { _ in },
             clearNotifications: @escaping @MainActor () -> Void = {},
             post: @escaping @MainActor (String) -> Void = { _ in }) {
            self.isActive = isActive
            self.request = request
            self.cancel = cancel
            self.setBadge = setBadge
            self.notify = notify
            self.clearNotifications = clearNotifications
            self.post = post
        }

        /// Nothing (iOS, and a hosted unit-test run).
        static let none = Output(isActive: { true }, request: { nil }, cancel: { _ in })
    }

    static let shared = TurnAttention(output: TurnAttention.platformOutput)

    private let output: Output
    private let settings: @MainActor () -> TurnAttentionPolicy.Settings
    /// The request still bouncing (nil: none).
    private(set) var pending: Int?
    /// The Dock badge is showing.
    private(set) var badged = false
    /// A notification was posted since the app was last in front.
    private(set) var notified = false
    /// The need the bounce, the badge and the notification stand for (nil: none shown).
    private(set) var attending: AttentionNeed?
    private var started = false
    private var lastTurn: TurnCue?
    /// The needs (other than turns) already seen open, newest last: each asks once.
    private var openedNeeds: [AttentionNeed] = []
    private static let openedMemory = 32

    /// `settings`: the user's choices (the app: MacSettings).
    init(output: Output, settings: (@MainActor () -> TurnAttentionPolicy.Settings)? = nil) {
        self.output = output
        self.settings = settings ?? { MacSettings.shared.turnAttention }
    }

    /// My turn opened (`turn`: its once-per-turn key, TurnCue): per `TurnAttentionPolicy`, a
    /// bounce (a newer turn's replaces an older one still bouncing), the badge and the
    /// notification; the same turn seen open again asks nothing.
    func turnOpened(_ turn: TurnCue) {
        let isNew = turn != lastTurn
        lastTurn = turn
        let decision = TurnAttentionPolicy.decide(isNewTurn: isNew, isActive: output.isActive(), settings: settings())
        show(decision, for: .turn(turn)) { $0.notify(turn.action) }
    }

    /// Something else needs me (Mac: `GameAttentionWatcher`): my game's start or my draw in a
    /// Cut for a buck round. The same rules as a turn (`TurnAttentionPolicy`, the same settings),
    /// once per need, with its own words.
    func needOpened(_ need: AttentionNeed, title: String) {
        guard !openedNeeds.contains(need) else { return }
        openedNeeds.append(need)
        if openedNeeds.count > Self.openedMemory { openedNeeds.removeFirst() }
        let decision = TurnAttentionPolicy.decide(isNewTurn: true, isActive: output.isActive(), settings: settings())
        show(decision, for: need) { $0.post(title) }
    }

    /// That need closed without me (the server or a bot acted for my seat: the bid clock's 0,
    /// the draw's auto-draw, a bot's play; or the table went): what still asks for it is taken
    /// back, as when the app activates. Another need's attention stays.
    func needClosed(_ need: AttentionNeed) {
        guard attending == need else { return }
        clearShown()
    }

    /// A bot took my seat (playerLazyMode for it: the server's AFK timeout) while the app is not
    /// in front: nothing waits for me now, so the badge and the bounce go, and, opted in, one
    /// notification says so (it replaces the turn's).
    func botPlaysForMe() {
        guard !output.isActive() else { return }
        clearShown()
        guard settings().notifies else { return }
        notified = true
        output.post(TurnAttentionPolicy.botPlayingTitle)
    }

    private func show(_ decision: TurnAttentionPolicy.Decision, for need: AttentionNeed,
                      notify: (Output) -> Void) {
        guard decision != .none else { return }
        attending = need
        if decision.bounce {
            if let old = pending { output.cancel(old) }
            pending = output.request()
        }
        if decision.badge, !badged {
            badged = true
            output.setBadge(true)
        }
        if decision.notify {
            notified = true
            notify(output)
        }
    }

    /// The app came to the front: the bounce is cancelled, the badge cleared and the turn's
    /// notifications taken out of Notification Center.
    func appActivated() {
        clearShown()
    }

    private func clearShown() {
        attending = nil
        if let id = pending {
            pending = nil
            output.cancel(id)
        }
        if badged {
            badged = false
            output.setBadge(false)
        }
        if notified {
            notified = false
            output.clearNotifications()
        }
    }

    /// Follows the app's activation (the app's launch; once).
    func start() {
        guard !started else { return }
        started = true
        TurnAttention.observeActivation { [weak self] in self?.appActivated() }
    }
}
