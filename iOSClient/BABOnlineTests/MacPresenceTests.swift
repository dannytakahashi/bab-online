#if os(macOS)
import XCTest
import AppKit
@testable import BAB_Online

/// AppPresence on the Mac (Platform/AppPresence+macOS.swift, plan §3.8): the system's sleep,
/// screen lock and fast user switching, posted as the system posts them (on private centres
/// standing in for NSWorkspace's, the distributed one and the app's), mute voice and keep the
/// socket alive like an iOS background, and their end restores voice and, after more than
/// `MacAway.probeAfter`, checks the connection. Losing focus, hiding the app and minimizing the
/// window never mute, silence or probe anything. MacPresenceClockTests covers the clock.
@MainActor
final class MacPresenceTests: XCTestCase {
    private final class Recorder: AppPresence.Target {
        var calls: [String] = []
        var isBackgroundTaskActive = false
        var isConnected = true
        func beginBackgroundKeepAlive() { calls.append("beginKeepAlive") }
        func endBackgroundKeepAlive() { calls.append("endKeepAlive") }
        func forceReconnect() { calls.append("forceReconnect") }
        func resumeAfterKeepAlive() { calls.append("resumeAfterKeepAlive") }
        func voiceBackgrounded() { calls.append("voiceBackground") }
        func voiceForegrounded() { calls.append("voiceForeground") }
    }

    private var clock: TimeInterval = 1000
    private var probes = 0
    /// What `napAllowed` answers (AppNapGuard: true in the main room).
    private var napAllowed = true
    private var recorder: Recorder!
    private var appPresence: AppPresence!
    private var presence: MacPresence!
    private var workspace: NotificationCenter!
    private var distributed: NotificationCenter!
    private var posts: NotificationCenter!
    private var application: NotificationCenter!
    private var heard: [Notification.Name] = []
    private var tokens: [NSObjectProtocol] = []

    override func setUp() {
        super.setUp()
        clock = 1000
        probes = 0
        napAllowed = true
        heard = []
        let r = Recorder()
        recorder = r
        appPresence = AppPresence(target: { r })
        workspace = NotificationCenter()
        distributed = NotificationCenter()
        posts = NotificationCenter()
        application = NotificationCenter()
        presence = MacPresence(workspace: workspace, distributed: distributed, posts: posts, application: application,
                               now: { [unowned self] in self.clock },
                               napAllowed: { [unowned self] in self.napAllowed },
                               probe: { [unowned self] in self.probes += 1 })
        presence.start(presence: appPresence)
        for name in [MacPresence.wentAwayNotification, MacPresence.cameBackNotification] {
            tokens.append(posts.addObserver(forName: name, object: nil, queue: nil) { [unowned self] n in
                MainActor.assumeIsolated { self.heard.append(n.name) }
            })
        }
    }

    override func tearDown() {
        tokens.forEach { posts.removeObserver($0) }
        tokens = []
        super.tearDown()
    }

    /// Posts `name` on `center` and lets the main queue run the observers.
    private func post(_ name: Notification.Name, on center: NotificationCenter) {
        center.post(name: name, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }

    private static let locked = Notification.Name("com.apple.screenIsLocked")
    private static let unlocked = Notification.Name("com.apple.screenIsUnlocked")

    private let goneAway = ["voiceBackground", "beginKeepAlive"]

    // MARK: away and back

    func testSleepMutesAndKeepsTheSocketThenAShortWakeRestores() {
        post(NSWorkspace.willSleepNotification, on: workspace)
        XCTAssertEqual(recorder.calls, goneAway, "the mic muted, the keep-alive begun, as an iOS background")
        XCTAssertTrue(presence.away.asleep)
        XCTAssertTrue(appPresence.didEnterBackground)
        XCTAssertEqual(heard, [MacPresence.wentAwayNotification], "the bid tune and the table sounds stop")
        recorder.calls = []
        clock += 10
        post(NSWorkspace.didWakeNotification, on: workspace)
        XCTAssertEqual(recorder.calls, ["voiceForeground", "endKeepAlive"], "connected: kept, no probe")
        XCTAssertFalse(appPresence.didEnterBackground)
        XCTAssertEqual(heard, [MacPresence.wentAwayNotification, MacPresence.cameBackNotification])
    }

    func testAShortWakeWithTheSocketDownReconnects() {
        post(NSWorkspace.willSleepNotification, on: workspace)
        recorder.calls = []
        recorder.isConnected = false
        clock += 5
        post(NSWorkspace.didWakeNotification, on: workspace)
        XCTAssertEqual(recorder.calls, ["voiceForeground", "endKeepAlive", "forceReconnect"])
    }

    func testALongSleepProbesTheConnectionOnWake() {
        post(NSWorkspace.willSleepNotification, on: workspace)
        recorder.calls = []
        clock += MacAway.probeAfter + 1
        post(NSWorkspace.didWakeNotification, on: workspace)
        XCTAssertEqual(recorder.calls, ["voiceForeground", "resumeAfterKeepAlive"])
    }

    func testTheScreenLockIsAnAbsenceToo() {
        post(Self.locked, on: distributed)
        XCTAssertEqual(recorder.calls, goneAway)
        XCTAssertTrue(presence.away.locked)
        recorder.calls = []
        clock += 120
        post(Self.unlocked, on: distributed)
        XCTAssertEqual(recorder.calls, ["voiceForeground", "resumeAfterKeepAlive"], "two minutes locked: the connection is checked")
        XCTAssertFalse(presence.away.isAway)
    }

    func testAFastUserSwitchIsAnAbsenceToo() {
        post(NSWorkspace.sessionDidResignActiveNotification, on: workspace)
        XCTAssertEqual(recorder.calls, goneAway)
        XCTAssertTrue(presence.away.sessionAway)
        recorder.calls = []
        clock += 3
        post(NSWorkspace.sessionDidBecomeActiveNotification, on: workspace)
        XCTAssertEqual(recorder.calls, ["voiceForeground", "endKeepAlive"])
    }

    /// Locked, then asleep, then awake but still locked: one absence, and only the unlock ends
    /// it (timed from the lock).
    func testOverlappingAbsencesAreOne() {
        post(Self.locked, on: distributed)
        clock += 5
        post(NSWorkspace.willSleepNotification, on: workspace)
        clock += 3600
        post(NSWorkspace.didWakeNotification, on: workspace)
        XCTAssertEqual(recorder.calls, goneAway, "still locked: nothing comes back yet")
        XCTAssertTrue(presence.away.isAway)
        clock += 10
        post(Self.unlocked, on: distributed)
        XCTAssertEqual(recorder.calls, goneAway + ["voiceForeground", "resumeAfterKeepAlive"])
        XCTAssertEqual(heard, [MacPresence.wentAwayNotification, MacPresence.cameBackNotification])
    }

    func testARepeatedEventChangesNothing() {
        post(Self.locked, on: distributed)
        post(Self.locked, on: distributed)
        XCTAssertEqual(recorder.calls, goneAway)
        recorder.calls = []
        post(Self.unlocked, on: distributed)
        post(Self.unlocked, on: distributed)
        XCTAssertEqual(recorder.calls, ["voiceForeground", "endKeepAlive"])
        XCTAssertEqual(heard.count, 2)
    }

    /// `start` observes once: a second start adds no second set of observers.
    func testStartingTwiceObservesOnce() {
        presence.start(presence: appPresence)
        post(NSWorkspace.willSleepNotification, on: workspace)
        XCTAssertEqual(recorder.calls, goneAway)
    }

    // MARK: never an absence

    /// Another app in front, the app hidden (Cmd-H), the window minimized or covered: sound, mic
    /// and socket stay as they are (plan §3.8: this fixes iOS's scenePhase rule on the Mac).
    func testLosingFocusHidingAndMinimizingNeverMuteOrSilence() {
        let notAway: [Notification.Name] = [
            NSApplication.didResignActiveNotification, NSApplication.willResignActiveNotification,
            NSApplication.didHideNotification, NSApplication.willHideNotification,
            NSApplication.didChangeOcclusionStateNotification,
            NSWindow.didMiniaturizeNotification, NSWindow.willMiniaturizeNotification,
            NSWindow.didChangeOcclusionStateNotification, NSWindow.didResignKeyNotification,
            NSWorkspace.didHideApplicationNotification, NSWorkspace.didDeactivateApplicationNotification,
            NSWorkspace.screensDidSleepNotification,
        ]
        for name in notAway {
            for center in [workspace!, distributed!, application!] { post(name, on: center) }
        }
        XCTAssertEqual(recorder.calls, [], "nothing muted, no keep-alive, no probe")
        XCTAssertFalse(presence.away.isAway)
        XCTAssertFalse(appPresence.didEnterBackground)
        XCTAssertEqual(heard, [], "the tune and the sounds go on")
        XCTAssertEqual(probes, 0)
        // and coming back to the front after a short while changes nothing either
        clock += 5
        post(NSApplication.didBecomeActiveNotification, on: application)
        post(NSApplication.didUnhideNotification, on: application)
        post(NSWindow.didDeminiaturizeNotification, on: application)
        XCTAssertEqual(recorder.calls, [])
        XCTAssertEqual(probes, 0)
    }

    /// The display sleeping on its own (the Mac awake) is not an absence: a game on a Mac whose
    /// screen dimmed keeps its voice.
    func testOnlyTheSystemsSleepCounts() {
        post(NSWorkspace.screensDidSleepNotification, on: workspace)
        post(NSWorkspace.screensDidWakeNotification, on: workspace)
        XCTAssertEqual(recorder.calls, [])
    }

    // MARK: back in front after a nap (plan §2.8: the main room's App Nap)

    /// Back in front after napping in the main room for longer than `MacAway.probeAfter`: the
    /// connection check runs once, and nothing is muted, kept alive or silenced.
    func testALongNapInTheMainRoomProbesOnActivation() {
        post(NSApplication.didResignActiveNotification, on: application)
        clock += MacAway.probeAfter + 1
        post(NSApplication.didBecomeActiveNotification, on: application)
        XCTAssertEqual(probes, 1, "the connection is checked")
        XCTAssertEqual(recorder.calls, [], "no mute, no keep-alive")
        XCTAssertEqual(heard, [])
        // a second activation without a resign in between checks nothing more
        clock += MacAway.probeAfter + 1
        post(NSApplication.didBecomeActiveNotification, on: application)
        XCTAssertEqual(probes, 1)
        // nor does a later short absence from the front
        post(NSApplication.didResignActiveNotification, on: application)
        clock += 5
        post(NSApplication.didBecomeActiveNotification, on: application)
        XCTAssertEqual(probes, 1)
    }

    /// Exactly `probeAfter` is not longer than it; a launch (never resigned) checks nothing.
    func testAShortNapOrALaunchNeverProbes() {
        post(NSApplication.didBecomeActiveNotification, on: application)
        XCTAssertEqual(probes, 0, "the launch: it never resigned")
        post(NSApplication.didResignActiveNotification, on: application)
        clock += MacAway.probeAfter
        post(NSApplication.didBecomeActiveNotification, on: application)
        XCTAssertEqual(probes, 0, "not longer than probeAfter")
    }

    /// Out of the main room (a lobby, the table: App Nap is held off there) the same gap checks
    /// nothing; what decides is where the app is when it comes back.
    func testNoProbeWhereAppNapIsNotAllowed() {
        napAllowed = false
        post(NSApplication.didResignActiveNotification, on: application)
        clock += MacAway.probeAfter + 1
        post(NSApplication.didBecomeActiveNotification, on: application)
        XCTAssertEqual(probes, 0)
        XCTAssertEqual(recorder.calls, [])
    }

    /// While the Mac is away (the screen locked) the activation leaves the check to the return,
    /// which runs AppPresence's own; and a return from sleep restarts the nap's count, so an
    /// activation soon after the wake checks nothing more.
    func testWhileAwayOrJustBackTheReturnDoesTheCheck() {
        post(NSApplication.didResignActiveNotification, on: application)
        post(Self.locked, on: distributed)
        clock += MacAway.probeAfter + 1
        post(NSApplication.didBecomeActiveNotification, on: application)
        XCTAssertEqual(probes, 0, "away: the unlock checks")
        recorder.calls = []
        post(Self.unlocked, on: distributed)
        XCTAssertEqual(recorder.calls, ["voiceForeground", "resumeAfterKeepAlive"], "the return's own check")
        XCTAssertEqual(probes, 0)

        // resigned, then a long sleep: the wake checks, and the count starts again from it
        post(NSApplication.didResignActiveNotification, on: application)
        clock += 5
        post(NSWorkspace.willSleepNotification, on: workspace)
        clock += 10 * MacAway.probeAfter
        recorder.calls = []
        post(NSWorkspace.didWakeNotification, on: workspace)
        XCTAssertEqual(recorder.calls, ["voiceForeground", "resumeAfterKeepAlive"])
        clock += 5
        post(NSApplication.didBecomeActiveNotification, on: application)
        XCTAssertEqual(probes, 0, "5 s since the wake's check")

        // and a long nap after such a wake still checks once
        post(NSApplication.didResignActiveNotification, on: application)
        clock += MacAway.probeAfter + 1
        post(NSApplication.didBecomeActiveNotification, on: application)
        XCTAssertEqual(probes, 1)
    }

    /// The pure rule: only after longer than `probeAfter`, only where App Nap is allowed, never
    /// while away, never on a launch.
    func testTheActivationProbeTable() {
        let after = MacAway.probeAfter
        let rows: [(TimeInterval?, Bool, Bool, Bool)] = [
            (nil, true, false, false),
            (0, true, false, false),
            (after, true, false, false),
            (after + 0.5, true, false, true),
            (after + 1, true, false, true),
            (3600, true, false, true),
            (after + 1, false, false, false),
            (after + 1, true, true, false),
            (after + 1, false, true, false),
            (nil, false, true, false),
        ]
        for (inactiveFor, nap, away, want) in rows {
            XCTAssertEqual(MacAway.probesOnActivation(inactiveFor: inactiveFor, napAllowed: nap, away: away), want,
                           "inactiveFor \(String(describing: inactiveFor)), napAllowed \(nap), away \(away)")
        }
    }

    // MARK: the names shared code listens to

    func testTheSharedNamesAreTheMacs() {
        // Mac PR4: the tune also stops while the app is not active when Settings > Sound keeps
        // the sounds to the active app, and resumes on soundsResumed, which the Mac's return
        // posts with cameBack (MacSettingsWindowTests.testTheTuneStopsAndResumesWithTheAppOnlyWhenSoundsAreKeptToIt)
        XCTAssertEqual(AppPresence.resignActiveNotifications,
                       [MacPresence.wentAwayNotification, MacPresence.soundsPausedNotification])
        XCTAssertEqual(AppPresence.becomeActiveNotification, MacPresence.soundsResumedNotification)
        XCTAssertEqual(AppPresence.willTerminateNotification, NSApplication.willTerminateNotification)
        XCTAssertTrue(AppPresence.coverNotifications.isEmpty, "no app-switcher snapshot to cover the reset link from")
    }

    /// The pure table: every event, from every state, moves only its own flag.
    func testTheAwayTable() {
        let events: [(MacAway.Event, WritableKeyPath<MacAway, Bool>, Bool)] = [
            (.willSleep, \.asleep, true), (.didWake, \.asleep, false),
            (.screenLocked, \.locked, true), (.screenUnlocked, \.locked, false),
            (.sessionResigned, \.sessionAway, true), (.sessionActivated, \.sessionAway, false),
        ]
        for a in [false, true] { for l in [false, true] { for s in [false, true] {
            let start = MacAway(asleep: a, locked: l, sessionAway: s)
            for (event, flag, value) in events {
                var want = start
                want[keyPath: flag] = value
                XCTAssertEqual(start.applying(event), want, "\(start) \(event)")
            }
        }}}
        XCTAssertNil(MacAway.transition(from: MacAway(locked: true), to: MacAway(asleep: true, locked: true), awayFor: 0))
        XCTAssertEqual(MacAway.transition(from: MacAway(), to: MacAway(locked: true), awayFor: 0), .background)
        XCTAssertEqual(MacAway.transition(from: MacAway(locked: true), to: MacAway(), awayFor: 30), .foreground(withinKeepAlive: true))
        XCTAssertEqual(MacAway.transition(from: MacAway(locked: true), to: MacAway(), awayFor: 31), .foreground(withinKeepAlive: false))
    }
}
#endif
