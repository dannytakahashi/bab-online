#if os(macOS)
import AppKit
import Combine

// The macOS half of AppPresence+iOS.swift: the same names as the iOS half, fed by sleep, the
// screen lock and fast user switching (MacPresence). Never by SwiftUI's scenePhase: on macOS
// that goes to `.background` when the window is minimized, and a minimized, hidden or
// unfocused window must keep its sound, its mic and its socket.

extension AppPresence {
    /// May a table sound or the bid clock's tune play: unless the Mac is asleep, its screen is
    /// locked or another user's session is in front, and, with Settings > Sound & Voice's "Play table
    /// sounds when BAB Online isn't the active app" off, only while the app is active
    /// (MacSoundPolicy).
    var mayPlaySound: Bool {
        MacSoundPolicy.mayPlay(away: MacPresence.shared.away.isAway, appActive: NSApp.isActive,
                               playsWhenInactive: MacSettings.shared.playsSoundsWhenInactive)
    }

    /// Posted when the Mac goes away (sleep, the screen lock, a user switch), or the app stops
    /// being active with the sounds kept to the active app: the tune stops.
    nonisolated static let resignActiveNotifications = [MacPresence.wentAwayNotification,
                                                        MacPresence.soundsPausedNotification]
    /// Posted when sound may play again (the Mac is back, or the app active again with the sounds
    /// kept to it): the tune comes back at its place.
    nonisolated static let becomeActiveNotification = MacPresence.soundsResumedNotification
    /// The app is about to be terminated (voice's SFU session sends its sfuLeave then).
    nonisolated static let willTerminateNotification = NSApplication.willTerminateNotification
    /// The admin panel's reset link is never covered on macOS (no app-switcher snapshot).
    nonisolated static let coverNotifications: [(Notification.Name, Bool)] = []

    /// Starts following sleep, the screen lock and user switching (the app's launch).
    func startMacPresence() {
        MacPresence.shared.start(presence: self)
    }
}

/// Whether a table sound or the bid clock's tune may play on the Mac. Pure.
enum MacSoundPolicy {
    /// `away`: asleep, locked or another user's session (always silent); `appActive`: BAB Online
    /// is the active app; `playsWhenInactive`: the Sound setting (default on: a minimized,
    /// hidden or covered window keeps its sounds, plan §3.8).
    static func mayPlay(away: Bool, appActive: Bool, playsWhenInactive: Bool) -> Bool {
        guard !away else { return false }
        return appActive || playsWhenInactive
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

    /// Whether the app becoming active `inactiveFor` seconds after it resigned (nil: it never
    /// resigned, the launch) checks the connection: only where App Nap was allowed while it was
    /// in the background (`napAllowed`: the main room, AppNapGuard), never while the Mac is away
    /// (its return runs its own check), and only after longer than `probeAfter`, as a return
    /// from sleep. Losing focus itself never mutes or silences anything. Pure.
    static func probesOnActivation(inactiveFor: TimeInterval?, napAllowed: Bool, away: Bool) -> Bool {
        guard let inactiveFor, napAllowed, !away else { return false }
        return inactiveFor > probeAfter
    }
}

/// Follows NSWorkspace's sleep and session notifications and the distributed screen-lock ones,
/// and runs AppPresence's background and foreground effects (the mic muted and restored, the
/// connection check) when the Mac goes away and comes back. Also follows the app's own
/// activation: back in front after napping in the main room for longer than
/// `MacAway.probeAfter`, the connection is checked (plan §2.8), nothing else.
@MainActor
final class MacPresence {
    static let shared = MacPresence()

    nonisolated static let wentAwayNotification = Notification.Name("BABMacPresenceWentAway")
    nonisolated static let cameBackNotification = Notification.Name("BABMacPresenceCameBack")
    /// The app stopped being active while table sounds are kept to the active app (MacSettings'
    /// `playsSoundsWhenInactive` off): the bid clock's tune stops.
    nonisolated static let soundsPausedNotification = Notification.Name("BABMacSoundsPaused")
    /// Sound may play again: the Mac came back, or the app became active again with the sounds
    /// kept to it (the tune resyncs at its place).
    nonisolated static let soundsResumedNotification = Notification.Name("BABMacSoundsResumed")

    private(set) var away = MacAway()
    private var wentAwayAt: TimeInterval?
    /// When the app last resigned active (nil: it is active).
    private var resignedAt: TimeInterval?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private weak var presence: AppPresence?

    private let workspace: NotificationCenter
    private let distributed: NotificationCenter
    private let posts: NotificationCenter
    private let application: NotificationCenter
    private let now: () -> TimeInterval
    private let napAllowed: @MainActor () -> Bool
    private let probe: @MainActor () -> Void
    private let playsSoundsWhenInactive: @MainActor () -> Bool

    /// Seconds on a clock that keeps counting while the Mac sleeps: Darwin's CLOCK_MONOTONIC_RAW,
    /// which is mach_continuous_time. `ProcessInfo.systemUptime` and DispatchTime stop during
    /// sleep, so with them a lid closed overnight would read as the few seconds awake around it,
    /// and the return would skip the connection check. Not CLOCK_MONOTONIC (used until
    /// 2026-12-08): on Darwin it is the calendar clock less the boot time, which also counts sleep
    /// but moves with the clock's corrections (measured 6.7 s off mach_continuous_time on a Mac,
    /// and on fresh VMs, GitHub's runner included, 0.6 to 1 s behind the uptime clock).
    nonisolated static let continuousClock = CLOCK_MONOTONIC_RAW
    nonisolated static func continuousNow() -> TimeInterval {
        Double(clock_gettime_nsec_np(continuousClock)) / 1e9
    }

    /// `application`: NSApplication's activation notifications; `napAllowed`: whether App Nap is
    /// allowed now (the main room); `probe`: the connection check after a nap.
    init(workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
         distributed: NotificationCenter = DistributedNotificationCenter.default(),
         posts: NotificationCenter = .default,
         application: NotificationCenter = .default,
         now: @escaping () -> TimeInterval = MacPresence.continuousNow,
         napAllowed: @escaping @MainActor () -> Bool = { AppNapGuard.shared.checksOnActivation },
         probe: @escaping @MainActor () -> Void = { SocketService.shared.resumeAfterKeepAlive() },
         playsSoundsWhenInactive: @escaping @MainActor () -> Bool = { MacSettings.shared.playsSoundsWhenInactive }) {
        self.workspace = workspace
        self.distributed = distributed
        self.posts = posts
        self.application = application
        self.now = now
        self.napAllowed = napAllowed
        self.probe = probe
        self.playsSoundsWhenInactive = playsSoundsWhenInactive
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
        let activation: [(Notification.Name, Bool)] = [
            (NSApplication.didResignActiveNotification, false),
            (NSApplication.didBecomeActiveNotification, true),
        ]
        observers += activation.map { name, active in
            (application, application.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleActivation(active: active) }
            })
        }
    }

    /// The app resigned (`active` false) or became active: after a nap in the main room longer
    /// than `MacAway.probeAfter`, the connection check (the socket kept if it answers at once).
    func handleActivation(active: Bool) {
        let t = now()
        // the sounds kept to the active app (Settings > Sound & Voice): the tune stops and comes back
        // with the app's activation (a Mac away has its own notifications)
        if !playsSoundsWhenInactive(), !away.isAway {
            posts.post(name: active ? Self.soundsResumedNotification : Self.soundsPausedNotification, object: nil)
        }
        guard active else {
            resignedAt = t
            return
        }
        let inactiveFor = resignedAt.map { t - $0 }
        resignedAt = nil
        guard MacAway.probesOnActivation(inactiveFor: inactiveFor, napAllowed: napAllowed(), away: away.isAway)
        else { return }
        print("[App] Mac active after \(Int(inactiveFor ?? 0)) s in the background: checking the connection")
        probe()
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
            // the return checked the connection: an activation later counts from now
            if resignedAt != nil { resignedAt = t }
            posts.post(name: Self.cameBackNotification, object: nil)
            posts.post(name: Self.soundsResumedNotification, object: nil)
            presence?.didEnterBackground = false
        }
        presence?.perform(transition)
    }
}
#endif
