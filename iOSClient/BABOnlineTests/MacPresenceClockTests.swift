#if os(macOS)
import XCTest
@testable import BAB_Online

/// MacPresence's clock and the activation check (Platform/AppPresence+macOS.swift), with an
/// injected clock and private notification centres: a sleep longer than `MacAway.probeAfter`
/// probes the connection on wake, and the app becoming active after napping in the main room
/// does too. (The full MacPresenceTests suite comes with the macOS unit plan, PR2b.)
@MainActor
final class MacPresenceClockTests: XCTestCase {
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
    private var napAllowed = true
    private var probes = 0
    private var recorder: Recorder!
    private var appPresence: AppPresence!
    private var presence: MacPresence!

    override func setUp() {
        super.setUp()
        clock = 1000
        napAllowed = true
        probes = 0
        let r = Recorder()
        recorder = r
        appPresence = AppPresence(target: { r })
        presence = MacPresence(workspace: NotificationCenter(), distributed: NotificationCenter(),
                               posts: NotificationCenter(), application: NotificationCenter(),
                               now: { [unowned self] in self.clock },
                               napAllowed: { [unowned self] in self.napAllowed },
                               probe: { [unowned self] in self.probes += 1 })
        presence.start(presence: appPresence)
    }

    func testTheDefaultClockKeepsCountingThroughSleep() {
        // CLOCK_MONOTONIC on Darwin includes sleep, so it is never behind systemUptime, which does not
        XCTAssertGreaterThanOrEqual(MacPresence.continuousNow(), ProcessInfo.processInfo.systemUptime - 1)
    }

    func testAnOvernightSleepProbesTheConnectionOnWake() {
        presence.handle(.willSleep)
        clock += 8 * 3600
        recorder.calls = []
        presence.handle(.didWake)
        XCTAssertEqual(recorder.calls, ["voiceForeground", "resumeAfterKeepAlive"])
    }

    func testAShortSleepKeepsTheConnectionIfConnected() {
        presence.handle(.willSleep)
        clock += 10
        recorder.calls = []
        presence.handle(.didWake)
        XCTAssertEqual(recorder.calls, ["voiceForeground", "endKeepAlive"])
    }

    func testActivationAfterANapInTheMainRoomProbes() {
        presence.handleActivation(active: false)
        clock += MacAway.probeAfter + 1
        presence.handleActivation(active: true)
        XCTAssertEqual(probes, 1)
        XCTAssertEqual(recorder.calls, [], "losing and regaining focus never mutes or runs a transition")
    }

    func testActivationProbesOnlyWhereNapWasAllowedAndAfterLongEnough() {
        presence.handleActivation(active: false)
        clock += 10
        presence.handleActivation(active: true)
        XCTAssertEqual(probes, 0, "back within probeAfter")

        napAllowed = false
        presence.handleActivation(active: false)
        clock += 600
        presence.handleActivation(active: true)
        XCTAssertEqual(probes, 0, "seated: AppNapGuard held the activity, nothing napped")

        presence.handleActivation(active: true)
        XCTAssertEqual(probes, 0, "the launch's activation, never resigned")
    }

    func testAWakeWhileInactiveRestartsTheActivationClock() {
        presence.handleActivation(active: false)
        presence.handle(.willSleep)
        clock += 3600
        presence.handle(.didWake)
        clock += 5
        presence.handleActivation(active: true)
        XCTAssertEqual(probes, 0, "the wake just checked the connection")
    }

    func testTheActivationRule() {
        XCTAssertFalse(MacAway.probesOnActivation(inactiveFor: nil, napAllowed: true, away: false))
        XCTAssertFalse(MacAway.probesOnActivation(inactiveFor: 30, napAllowed: true, away: false))
        XCTAssertTrue(MacAway.probesOnActivation(inactiveFor: 31, napAllowed: true, away: false))
        XCTAssertFalse(MacAway.probesOnActivation(inactiveFor: 31, napAllowed: false, away: false))
        XCTAssertFalse(MacAway.probesOnActivation(inactiveFor: 31, napAllowed: true, away: true))
    }
}
#endif
