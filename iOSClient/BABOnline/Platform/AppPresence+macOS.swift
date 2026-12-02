#if os(macOS)
import AppKit
import Combine

// The macOS half of AppPresence+iOS.swift: the same names as the iOS half, fed by sleep, the
// screen lock and fast user switching (MacPresence). Never by SwiftUI's scenePhase: on macOS
// that goes to `.background` when the window is minimized, and a minimized, hidden or
// unfocused window must keep its sound, its mic and its socket.

extension AppPresence {
    /// May a table sound or the bid clock's tune play: unless the Mac is asleep, its screen is
    /// locked or another user's session is in front.
    var mayPlaySound: Bool { !MacPresence.shared.away.isAway }

    /// Posted when the Mac goes away (sleep, the screen lock, a user switch): the tune stops.
    nonisolated static let resignActiveNotifications = [MacPresence.wentAwayNotification]
    /// Posted when it is back (the tune comes back at its place).
    nonisolated static let becomeActiveNotification = MacPresence.cameBackNotification
    /// The app is about to be terminated (voice's SFU session sends its sfuLeave then).
    nonisolated static let willTerminateNotification = NSApplication.willTerminateNotification
    /// The admin panel's reset link is never covered on macOS (no app-switcher snapshot).
    nonisolated static let coverNotifications: [(Notification.Name, Bool)] = []

    /// Starts following sleep, the screen lock and user switching (the app's launch).
    func startMacPresence() {
        MacPresence.shared.start(presence: self)
    }
}

/// Why the Mac is away from its user, as far as the app's sound, mic and socket care.
struct MacAway: Equatable {
    /// The system is asleep (NSWorkspace willSleep ... didWake).
    var asleep = false
    /// The screen is locked (com.apple.screenIsLocked ... screenIsUnlocked).
    var locked = false
    /// Another user's session is in front (fast user switching).
    var sessionAway = false

    var isAway: Bool { asleep || locked || sessionAway }

    /// What reaches MacAway from the system.
    enum Event: Equatable {
        case willSleep, didWake, screenLocked, screenUnlocked, sessionResigned, sessionActivated
    }

    /// `self` after `event`. Pure.
    func applying(_ event: Event) -> MacAway {
        var next = self
        switch event {
        case .willSleep: next.asleep = true
        case .didWake: next.asleep = false
        case .screenLocked: next.locked = true
        case .screenUnlocked: next.locked = false
        case .sessionResigned: next.sessionAway = true
        case .sessionActivated: next.sessionAway = false
        }
        return next
    }

    /// Away for longer than this and the connection is probed on return (iOS's background after
    /// the keep-alive ran out); shorter, it is kept unless it reports a disconnect.
    static let probeAfter: TimeInterval = 30

    /// The transition a move from `old` to `new` means (nil: none), `awayFor` seconds after it
    /// went away. Pure.
    static func transition(from old: MacAway, to new: MacAway, awayFor: TimeInterval) -> AppPresence.Transition? {
        switch (old.isAway, new.isAway) {
        case (false, true): return .background
        case (true, false): return .foreground(withinKeepAlive: awayFor <= probeAfter)
        default: return nil
        }
    }
}

/// Follows NSWorkspace's sleep and session notifications and the distributed screen-lock ones,
/// and runs AppPresence's background and foreground effects (the mic muted and restored, the
/// connection check) when the Mac goes away and comes back.
@MainActor
final class MacPresence {
    static let shared = MacPresence()

    nonisolated static let wentAwayNotification = Notification.Name("BABMacPresenceWentAway")
    nonisolated static let cameBackNotification = Notification.Name("BABMacPresenceCameBack")

    private(set) var away = MacAway()
    private var wentAwayAt: TimeInterval?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private weak var presence: AppPresence?

    private let workspace: NotificationCenter
    private let distributed: NotificationCenter
    private let posts: NotificationCenter
    private let now: () -> TimeInterval

    init(workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
         distributed: NotificationCenter = DistributedNotificationCenter.default(),
         posts: NotificationCenter = .default,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.workspace = workspace
        self.distributed = distributed
        self.posts = posts
        self.now = now
    }

    /// Observes the system once (later calls change nothing).
    func start(presence: AppPresence) {
        self.presence = presence
        guard observers.isEmpty else { return }
        let feeds: [(NotificationCenter, Notification.Name, MacAway.Event)] = [
            (workspace, NSWorkspace.willSleepNotification, .willSleep),
            (workspace, NSWorkspace.didWakeNotification, .didWake),
            (workspace, NSWorkspace.sessionDidResignActiveNotification, .sessionResigned),
            (workspace, NSWorkspace.sessionDidBecomeActiveNotification, .sessionActivated),
            (distributed, Notification.Name("com.apple.screenIsLocked"), .screenLocked),
            (distributed, Notification.Name("com.apple.screenIsUnlocked"), .screenUnlocked),
        ]
        observers = feeds.map { center, name, event in
            (center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handle(event) }
            })
        }
    }

    /// `event`'s effects: the tune's notification and AppPresence's transition, if any.
    func handle(_ event: MacAway.Event) {
        let old = away
        away = old.applying(event)
        let t = now()
        let awayFor = wentAwayAt.map { t - $0 } ?? 0
        guard let transition = MacAway.transition(from: old, to: away, awayFor: awayFor) else { return }
        print("[App] Mac \(event): \(transition)")
        switch transition {
        case .background:
            wentAwayAt = t
            posts.post(name: Self.wentAwayNotification, object: nil)
            presence?.didEnterBackground = true
        case .foreground:
            wentAwayAt = nil
            posts.post(name: Self.cameBackNotification, object: nil)
            presence?.didEnterBackground = false
        }
        presence?.perform(transition)
    }
}
#endif
