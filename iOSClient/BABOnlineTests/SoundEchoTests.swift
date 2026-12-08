import Combine
import XCTest
@testable import BAB_Online

/// The table sounds duck while the Mac's microphone is live on a speaker (owner 2026-12-07,
/// echo from the Mac; docs/claude/voice.md "macOS echo"). The rule and SoundPlayer's use of a
/// ducking, on both platforms; without one (iOS) every volume is the one of before.
@MainActor
final class SoundEchoTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "SoundEchoTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testTheGainDucksOnlyWithTheMicLiveOnASpeaker() {
        XCTAssertEqual(SoundEchoPolicy.gain(micLive: true, output: .speakers), 0.25)
        XCTAssertEqual(SoundEchoPolicy.gain(micLive: true, output: .headphones), 1)
        XCTAssertEqual(SoundEchoPolicy.gain(micLive: false, output: .speakers), 1)
        XCTAssertEqual(SoundEchoPolicy.gain(micLive: false, output: .headphones), 1)
        XCTAssertGreaterThan(SoundEchoPolicy.duckedGain, 0, "ducked, never silenced: the cues stay audible")
    }

    func testSoundsInVoiceProcessingsReferenceKeepTheirVolume() {
        // measured out loud on the owner's MacBook Pro (2026-12-07): in the reference the
        // canceller alone took them to the noise floor, past the duck's 13.8 dB
        XCTAssertEqual(SoundEchoPolicy.gain(micLive: true, output: .speakers, cancelled: true), 1)
        XCTAssertEqual(SoundEchoPolicy.gain(micLive: true, output: .speakers, cancelled: false), 0.25)
        XCTAssertEqual(SoundEchoPolicy.gain(micLive: false, output: .speakers, cancelled: true), 1)
    }

    func testTheOutputRule() {
        let p = SoundEchoPolicy.self
        let usb: UInt32 = 0x7573_6220  // 'usb '
        let airplay: UInt32 = 0x6169_7270  // 'airp'
        let speaker: UInt32 = 0x6973_706B  // 'ispk'
        // the owner's MacBook Pro: built-in speakers ('bltn', 'ispk'), the built-in mic another device
        XCTAssertEqual(p.output(transport: p.transportBuiltIn, dataSource: speaker, sameDeviceAsInput: false), .speakers)
        XCTAssertEqual(p.output(transport: p.transportBuiltIn, dataSource: p.dataSourceHeadphones, sameDeviceAsInput: false), .headphones)
        XCTAssertEqual(p.output(transport: p.transportBluetooth, dataSource: nil, sameDeviceAsInput: true), .headphones, "AirPods")
        XCTAssertEqual(p.output(transport: p.transportBluetoothLE, dataSource: nil, sameDeviceAsInput: false), .headphones)
        XCTAssertEqual(p.output(transport: usb, dataSource: nil, sameDeviceAsInput: true), .headphones, "a USB headset")
        XCTAssertEqual(p.output(transport: usb, dataSource: nil, sameDeviceAsInput: false), .speakers, "USB speakers")
        XCTAssertEqual(p.output(transport: airplay, dataSource: nil, sameDeviceAsInput: false), .speakers)
        XCTAssertEqual(p.output(transport: 0, dataSource: nil, sameDeviceAsInput: false), .speakers, "unknown: duck")
        XCTAssertEqual(p.output(transport: p.transportBuiltIn, dataSource: nil, sameDeviceAsInput: true), .speakers,
                       "a built-in device that records and plays is still the speakers")
    }

    private func player(_ out: RecordingOutput, tune: FakeTuneOutput, ducking: SoundDucking?) -> SoundPlayer {
        SoundPlayer(output: out, session: FakeSession(isAmbient: true), tune: tune, defaults: defaults,
                    isAppActive: { true }, isVoiceActive: { true }, ducking: ducking)
    }

    func testWithoutADuckingEveryVolumeIsAsBefore() {
        let out = RecordingOutput(), tune = FakeTuneOutput()
        let p = player(out, tune: tune, ducking: nil)
        XCTAssertEqual(p.duck, 1)
        p.play(.card)
        p.play(.overTrump)
        XCTAssertEqual(out.played.map(\.volume), [0.35, 0.35 * 0.8])
        XCTAssertTrue(p.startTune(endingIn: 20))
        p.volume = 0.5
        XCTAssertEqual(tune.log, ["start 20.0 @0.35", "volume 0.5"])
    }

    func testSoundsAndTheTunePlayAtTheDuckedGain() {
        let out = RecordingOutput(), tune = FakeTuneOutput()
        let duck = FakeDucking()
        let p = player(out, tune: tune, ducking: duck)
        p.play(.card)
        duck.gain = 0.25
        p.play(.deal)
        p.play(.overTrump)
        XCTAssertEqual(out.played.map(\.volume), [0.35, 0.35 * 0.25, 0.35 * 0.8 * 0.25])
        XCTAssertTrue(p.startTune(endingIn: 12))
        XCTAssertEqual(tune.log.last, "start 12.0 @0.09", "0.35 x 0.25")
        p.volume = 0.8
        XCTAssertEqual(tune.log.last, "volume 0.2")
    }

    func testAPlayingTuneFollowsTheDuckingMidTune() {
        let out = RecordingOutput(), tune = FakeTuneOutput()
        let duck = FakeDucking()
        let p = player(out, tune: tune, ducking: duck)
        XCTAssertTrue(p.startTune(endingIn: 25))
        duck.gain = 0.25  // the mic opened
        duck.gain = 0.25  // no change, nothing sent
        duck.gain = 1  // closed again
        XCTAssertEqual(tune.log, ["start 25.0 @0.35", "volume \(Float(0.35) * 0.25)", "volume 0.35"])
        p.volume = 0
        duck.gain = 0.25
        XCTAssertEqual(tune.log.last, "stop \(BidClockTune.fade)", "at volume 0 the ducking sets nothing")
    }
}

/// A ducking whose gain a test sets.
@MainActor
final class FakeDucking: SoundDucking {
    @Published var gain: Float = 1
    var gainPublisher: AnyPublisher<Float, Never> { $gain.removeDuplicates().eraseToAnyPublisher() }
}
