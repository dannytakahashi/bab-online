#if os(macOS)
import AVFoundation
import XCTest
@testable import BAB_Online

/// The Mac's voice engine plays the table sounds itself (`EngineVoiceIO` + `TableSoundMix`),
/// so they are in Apple's voice processing reference. Opt-in (`TEST_RUNNER_BAB_MAC_VOICEIO=1`):
/// the real AVAudioEngine on the default output, muted (the tart VM's sound device is the
/// host's speakers), clips of silence; run in the VM only.
final class MacVoiceMixTests: XCTestCase {
    func testTheEnginesOutputPlaysTheSoundsWhileItRuns() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BAB_MAC_VOICEIO"] == "1", "opt-in: TEST_RUNNER_BAB_MAC_VOICEIO=1")
        // 0.5 s of silence: audible nowhere, long enough to see it consumed
        let mix = TableSoundMix(decode: { _ in [Float](repeating: 0, count: 24_000) }, files: { ["quiet"] },
                                work: { $0() })
        let engine = EngineVoiceIO(muted: true, mix: mix)
        XCTAssertFalse(mix.isLive, "no engine: the players")
        _ = try engine.start(.outputOnly, render: { _, frames, out in out.update(repeating: 0, count: Int(frames)) },
                             deliver: { _, _, _ in }, changed: {})
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertTrue(mix.isLive, "the engine renders: sounds go to its output")
        XCTAssertTrue(mix.play(file: "quiet", volume: 1))
        XCTAssertEqual(mix.voiceCount, 1)
        Thread.sleep(forTimeInterval: 1)
        print("[MacVoiceIO] mix: live \(mix.isLive), voices left \(mix.voiceCount) after 1 s")
        XCTAssertEqual(mix.voiceCount, 0, "the engine's render callback played the 0.5 s clip through")
        engine.stop()
        Thread.sleep(forTimeInterval: TableSoundMix.liveWindow + 0.1)
        XCTAssertFalse(mix.isLive, "the engine stopped: the players again")
    }

    func testTheAppsSoundsTakeTheMix() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../BABOnline/Utils/SoundPlayer.swift").standardized, encoding: .utf8)
        XCTAssertTrue(source.contains("VoiceMixSoundOutput(fallback: AudioPlayerPool())"))
        XCTAssertTrue(source.contains("VoiceMixTuneOutput(fallback: AudioTuneOutput())"))
        let device = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../BABOnline/Voice/VoiceProcessingDevice+macOS.swift").standardized, encoding: .utf8)
        XCTAssertTrue(device.contains("mix?.mix(into: out, frames: n, rate: MacVoiceDevice.outputRate)"))
    }
}
#endif
