#if os(macOS)
import XCTest
@preconcurrency import WebRTC
@testable import BAB_Online

/// Voice on the Mac (Mac PR3, plan §2.11): MacVoiceAudio follows the default input and output
/// devices through a HAL seam (here a fake: no CoreAudio is touched), feeds RouteChurnMeter for
/// the `voiceRouteChurn` telemetry and makes every call again on a change mid-call (so the audio
/// device module opens the new default devices); with no
/// microphone it throws so the call listens only. Plan A's runtime proof: a negotiated call on
/// macOS plays out through the injected silent device, and the app's own manager (WebRTC's
/// default audio module) never starts under XCTest.
@MainActor
final class MacVoiceRoutingTests: XCTestCase {
    /// CoreAudio's default-device calls, by hand.
    final class FakeHAL: MacAudioHAL {
        var hasInput = true
        private var changed: (@MainActor (MacVoiceAudio.DeviceKind) -> Void)?
        private(set) var starts = 0
        private(set) var stops = 0
        var isListening: Bool { changed != nil }

        func hasDefaultInput() -> Bool { hasInput }
        func startListening(_ changed: @escaping @MainActor (MacVoiceAudio.DeviceKind) -> Void) {
            starts += 1
            self.changed = changed
        }
        func stopListening() {
            stops += 1
            changed = nil
        }
        /// The system changed a default device (the listener's call).
        func change(_ kind: MacVoiceAudio.DeviceKind) { changed?(kind) }
    }

    /// The coalescing timer, run by hand.
    final class Timers {
        var due: [@MainActor () -> Void] = []
        var delays: [TimeInterval] = []
        func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) {
            delays.append(delay)
            due.append(work)
        }
        @MainActor func run() {
            let now = due
            due = []
            now.forEach { $0() }
        }
    }

    private var managers: [VoiceChatManager] = []

    override func tearDown() async throws {
        for m in managers { m.shutdown() }
        managers = []
    }

    private func routing(_ hal: FakeHAL, _ timers: Timers, now: @escaping () -> TimeInterval = { 0 },
                         reports: ((String) -> Void)? = nil) -> MacVoiceAudio {
        MacVoiceAudio(hal: hal, now: now, after: { timers.after($0, $1) }, report: { reports?($0) })
    }

    private func waitUntil(_ what: String, timeout: TimeInterval = 10, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { return XCTFail("timed out: \(what)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    /// A Mac with no microphone: activate throws (the manager's call goes on listening only)
    /// and nothing listens to the HAL.
    func testNoInputDeviceThrowsAndListensToNothing() {
        let hal = FakeHAL(), timers = Timers()
        hal.hasInput = false
        let r = routing(hal, timers)
        XCTAssertThrowsError(try r.activate()) { XCTAssertTrue($0 is MacVoiceAudio.NoInputDevice) }
        XCTAssertEqual(hal.starts, 0)
        XCTAssertFalse(r.listening)
        r.deactivate()
        XCTAssertEqual(hal.stops, 0, "nothing to remove")
    }

    /// A default-device change feeds the meter at once and asks one restart after `settle`: the
    /// output and input changes of one switch (AirPods in) are one restart.
    func testADefaultDeviceChangeFeedsTheMeterAndRestartsTheTrackOnce() throws {
        let hal = FakeHAL(), timers = Timers()
        let r = routing(hal, timers)
        var restarts = 0
        r.onDefaultDeviceChange = { restarts += 1 }
        try r.activate()
        try r.activate()
        XCTAssertEqual(hal.starts, 1, "one listener pair while active")
        hal.change(.output)
        hal.change(.input)
        XCTAssertEqual(r.churnCount, 2, "every change counts for the telemetry")
        XCTAssertEqual(restarts, 0, "the restart waits for the switch to settle")
        XCTAssertEqual(timers.delays, [MacVoiceAudio.settle])
        timers.run()
        XCTAssertEqual(restarts, 1)
        XCTAssertEqual(r.restartsAsked, 1)
        // a later change is a new restart
        hal.change(.input)
        timers.run()
        XCTAssertEqual(restarts, 2)
    }

    /// The call's audio given back: the listeners go, a pending restart does nothing, the meter
    /// starts over, and a change no longer reaches anything.
    func testDeactivateStopsListeningAndDropsAPendingRestart() throws {
        let hal = FakeHAL(), timers = Timers()
        let r = routing(hal, timers)
        var restarts = 0
        r.onDefaultDeviceChange = { restarts += 1 }
        try r.activate()
        hal.change(.input)
        r.deactivate()
        XCTAssertFalse(hal.isListening)
        XCTAssertEqual(hal.stops, 1)
        XCTAssertEqual(r.churnCount, 0)
        timers.run()
        XCTAssertEqual(restarts, 0, "a restart scheduled before the deactivate does nothing")
        r.devicesChanged(.output)
        XCTAssertEqual(r.churnCount, 0)
        XCTAssertTrue(timers.due.isEmpty)
        // active again: listens again
        try r.activate()
        XCTAssertEqual(hal.starts, 2)
    }

    /// More than RouteChurnMeter.limit changes within its window is reported once, with the kinds.
    func testDeviceChurnIsReportedOnceOverTheLimit() throws {
        let hal = FakeHAL(), timers = Timers()
        var t: TimeInterval = 100
        var reports: [String] = []
        let r = routing(hal, timers, now: { t }, reports: { reports.append($0) })
        try r.activate()
        for i in 0..<RouteChurnMeter.limit {
            hal.change(i % 2 == 0 ? .input : .output)
            t += 0.1
        }
        XCTAssertEqual(reports, [], "at the limit: not yet")
        hal.change(.output)
        XCTAssertEqual(reports.count, 1)
        XCTAssertTrue(reports[0].contains("reasons 1:11, 2:10") || reports[0].contains("reasons 2:11, 1:10"), reports[0])
        hal.change(.input)
        XCTAssertEqual(reports.count, 1, "reported once")
    }

    /// End to end on macOS: two managers negotiate a real call through the silent devices (Plan A:
    /// playout starts on the injected device, so WebRTC's own macOS module never opened the HAL),
    /// the first call's claim activates the routing, and a default-device change makes the call
    /// again: the old call closes (no stream left, so the audio module stops its playout), a new
    /// offer goes to the same peer, and once it is answered the module starts playout again
    /// (where AudioDeviceMac takes the default device of that moment; the recording side is
    /// SfuVoiceTests' rebind test, whose published track records). The track, its mute, the
    /// peer's row and the routing stay.
    func testADeviceChangeMidCallMakesTheCallAgainSoTheModuleReopensItsDevices() async throws {
        let hal = FakeHAL(), timers = Timers()
        let r = routing(hal, timers)
        var offers: [RTCSessionDescription] = [], answers: [RTCSessionDescription] = []
        let da = SilentAudioDevice(), db = SilentAudioDevice()
        let a = VoiceChatManager.silent(sendOffer: { _, sdp, _ in offers.append(sdp) },
                                        configureAudioSession: { try r.activate() },
                                        deactivateAudioSession: { r.deactivate() },
                                        audioDevice: da)
        let b = VoiceChatManager.silent(sendAnswer: { _, sdp in answers.append(sdp) }, audioDevice: db)
        managers = [a, b]
        r.follow(a)
        XCTAssertFalse(VoiceChatManager.voiceDisabled, "voice is on in the macOS app (outside a fixture)")
        try await a.initialize()
        try await b.initialize()
        XCTAssertFalse(r.listening, "no call yet: the routing is not claimed")
        a.connectToPeer("B", username: "bob")
        try await waitUntil("A's offer") { offers.count == 1 }
        XCTAssertTrue(r.listening, "the first call claimed the routing")
        b.handleOffer(fromSocketId: "A", offer: offers[0], username: "amy")
        try await waitUntil("B's answer") { answers.count == 1 }
        a.handleAnswer(fromSocketId: "B", answer: answers[0])
        try await waitUntil("A stable") { a.signalingState(of: "B") == .stable }
        try await waitUntil("B plays out through its silent device") { db.playoutStarts > 0 }
        try await waitUntil("A plays out through its silent device") { da.playoutStarts > 0 }
        try await Task.sleep(nanoseconds: 200_000_000)
        let playouts = da.playoutStarts
        XCTAssertTrue(da.isPlaying, "playing before the change")

        let track = try XCTUnwrap(a.localTrackId)
        XCTAssertEqual(a.localTrackEnabled, false, "muted at the start")
        hal.change(.output)
        hal.change(.input)
        timers.run()
        XCTAssertEqual(a.audioRebinds, 1, "one rebind for the switch's two changes")
        try await waitUntil("the rebind ran") { a.audioRebindsDone == 1 }
        try await waitUntil("the old call closed: no stream left, so the module stopped playout") { !da.isPlaying }
        // the offer is made asynchronously: it may come after the old call has stopped
        try await waitUntil("the call offered again") { offers.count == 2 }
        XCTAssertEqual(a.peerInfos["B"]?.username, "bob", "the peer's row stays")
        XCTAssertTrue(r.listening, "the routing stays claimed across the rebind")
        b.handleOffer(fromSocketId: "A", offer: offers[1], username: "amy")
        try await waitUntil("B's second answer") { answers.count == 2 }
        a.handleAnswer(fromSocketId: "B", answer: answers[1])
        try await waitUntil("A stable again") { a.signalingState(of: "B") == .stable }
        try await waitUntil("A's module started playout again") { da.playoutStarts > playouts && da.isPlaying }
        XCTAssertTrue(a.sendsMic(to: "B"), "the new call sends the local track")
        XCTAssertEqual(a.trackLessAudioSenders("B"), 0)
        XCTAssertEqual(a.localTrackId, track, "the same track (its source is no device)")
        XCTAssertEqual(a.localTrackEnabled, false, "still muted")
        XCTAssertEqual(b.audioRebinds, 0)
    }

    /// Voice not running: a rebind changes nothing.
    func testARebindWithoutVoiceDoesNothing() {
        let a = VoiceChatManager.silent()
        managers = [a]
        a.rebindAudioDevices()
        XCTAssertEqual(a.audioRebinds, 0)
        XCTAssertNil(a.localTrackId)
    }

    /// The app's own manager (WebRTC's default macOS audio module) never starts under XCTest,
    /// whatever the screens say: wanted, with company, it stays off.
    func testTheAppsManagerNeverStartsUnderXCTest() async throws {
        let shared = VoiceChatManager.shared
        shared.ensureStarted()
        shared.setCompany(true, from: .lobby)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(shared.isActive)
        XCTAssertNil(shared.localTrackId)
        shared.clearCompany(from: .lobby)
        shared.shutdown()
    }
}
#endif
