import Foundation

/// What my turn asks of the user while the app is not in front (plan §3.8): the Dock icon's
/// bounce (Settings > Table "Bounce the Dock icon on my turn", default on), a Dock badge "!"
/// until the app is activated (always: it is quiet, and gone the moment the app is in front),
/// and, opted in ("Notify me when it's my turn", default off), a "Your turn to bid" / "Your
/// turn to play" notification. In front: nothing (the table's own chime and the hand say it).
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
}

/// The user's attention when my turn opens while the app is not in front (Mac PR3: the Dock
/// icon bounces once, `NSApp.requestUserAttention(.informationalRequest)`, and the request is
/// cancelled when the app becomes active; Mac PR4: the Dock badge and the opt-in notification,
/// both cleared on activation, and the bounce's setting; `TurnAttentionPolicy`). The seam is the
/// platform's (`TurnAttention+macOS`; iOS has the turn's haptic and sound, and its output does
/// nothing). ActionCoordinator calls `turnOpened` on the reducer's `.haptic(.myTurn)`, the live
/// edge into my own choice (never a snapshot, a catch-up, a watcher or a spectator).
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

        init(isActive: @escaping @MainActor () -> Bool,
             request: @escaping @MainActor () -> Int?,
             cancel: @escaping @MainActor (Int) -> Void,
             setBadge: @escaping @MainActor (Bool) -> Void = { _ in },
             notify: @escaping @MainActor (TurnAction) -> Void = { _ in },
             clearNotifications: @escaping @MainActor () -> Void = {}) {
            self.isActive = isActive
            self.request = request
            self.cancel = cancel
            self.setBadge = setBadge
            self.notify = notify
            self.clearNotifications = clearNotifications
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
    private var started = false
    private var lastTurn: TurnCue?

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
            output.notify(turn.action)
        }
    }

    /// The app came to the front: the bounce is cancelled, the badge cleared and the turn's
    /// notifications taken out of Notification Center.
    func appActivated() {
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
