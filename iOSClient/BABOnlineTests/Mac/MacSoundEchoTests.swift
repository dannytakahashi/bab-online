#if os(macOS)
import Combine
import CoreAudio
import XCTest
@testable import BAB_Online

/// `MacSoundDuck` (docs/claude/voice.md "macOS echo"): live microphone x output -> the gain,
/// the output followed only while the microphone is live.
@MainActor
final class MacSoundEchoTests: XCTestCase {
    final class FakeWatch: MacOutputWatch {
        var output: SoundEchoPolicy.Output = .speakers
        var changed: (@MainActor () -> Void)?
        var starts = 0, stops = 0, reads = 0
        func current() -> SoundEchoPolicy.Output { reads += 1; return output }
        func start(_ changed: @escaping @MainActor () -> Void) { starts += 1; self.changed = changed }
        func stop() { stops += 1; changed = nil }
        func set(_ o: SoundEchoPolicy.Output) { output = o; changed?() }
    }

    func testTheSDKsCodesAreThePolicys() {
        XCTAssertEqual(SoundEchoPolicy.transportBuiltIn, kAudioDeviceTransportTypeBuiltIn)
        XCTAssertEqual(SoundEchoPolicy.transportBluetooth, kAudioDeviceTransportTypeBluetooth)
        XCTAssertEqual(SoundEchoPolicy.transportBluetoothLE, kAudioDeviceTransportTypeBluetoothLE)
        XCTAssertEqual(SoundEchoPolicy.dataSourceHeadphones, 0x6864_706E, "'hdpn'")
    }

    func testTheDuckFollowsTheMicAndTheOutput() {
        let mic = CurrentValueSubject<Bool, Never>(false)
        let watch = FakeWatch()
        let duck = MacSoundDuck(micLive: mic.eraseToAnyPublisher(), watch: watch)
        var gains: [Float] = []
        let sub = duck.gainPublisher.sink { gains.append($0) }
        defer { sub.cancel() }
        XCTAssertEqual(duck.gain, 1)
        XCTAssertEqual(watch.starts, 0, "nothing listens while the mic is off")
        let stopsAtStart = watch.stops  // the first value (off) stops a watch that never started: harmless

        mic.send(true)  // unmuted in a call, on the speakers
        XCTAssertEqual(duck.gain, SoundEchoPolicy.duckedGain)
        XCTAssertEqual(watch.starts, 1)
        watch.set(.headphones)  // headphones in
        XCTAssertEqual(duck.gain, 1)
        watch.set(.speakers)
        XCTAssertEqual(duck.gain, SoundEchoPolicy.duckedGain)

        mic.send(false)  // muted
        XCTAssertEqual(duck.gain, 1)
        XCTAssertEqual(watch.stops, stopsAtStart + 1)
        let reads = watch.reads
        watch.output = .headphones
        XCTAssertEqual(watch.reads, reads, "no read while the mic is off")

        mic.send(true)  // unmuted with headphones on: read again at once
        XCTAssertEqual(duck.gain, 1)
        XCTAssertEqual(watch.starts, 2)
        XCTAssertEqual(gains, [1, 0.25, 1, 0.25, 1])
    }

    func testTheAppsDuckReadsTheVoiceManager() throws {
        // the shared duck is only made in the app (SoundPlayer.shared under XCTest is silent and
        // has none): this reads the source, so the live wiring is the manager's own flags
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("BABOnline/Voice/SoundEcho+macOS.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(source.contains("VoiceChatManager.shared.$ownsAudioSession"))
        XCTAssertTrue(source.contains(".combineLatest(VoiceChatManager.shared.$isSelfMuted)"))
        let player = try String(contentsOf: url.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Utils/SoundPlayer.swift"), encoding: .utf8)
        XCTAssertTrue(player.contains("let ducking: SoundDucking? = MacSoundDuck.shared"))
    }

    func testTheRealOutputReadsWithoutListening() {
        // CoreAudio read only (no device opened, nothing played): some answer, no crash
        let watch = CoreAudioOutputWatch()
        let o = watch.current()
        XCTAssertTrue(o == .speakers || o == .headphones)
        watch.stop()
    }
}
#endif
