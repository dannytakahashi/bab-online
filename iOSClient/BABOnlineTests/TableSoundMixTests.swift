import XCTest
@testable import BAB_Online

/// `TableSoundMix`: the table sounds and the bid tune inside voice's output during a call
/// (docs/claude/voice.md "Table sounds in voice's output"), and `SoundPlayer`'s outputs that
/// hand them to it while it renders and to the players otherwise.
final class TableSoundMixTests: XCTestCase {
    /// A clock the test moves; clips decoded at once (no queue).
    final class Clock: @unchecked Sendable {
        var ns: UInt64 = 1_000_000_000
        func advance(_ s: Double) { ns += UInt64(s * 1e9) }
    }

    private func makeMix(_ clock: Clock, clips: [String: [Float]] = ["a": [Float](repeating: 0.5, count: 480), "tune": (0..<4800).map { Float($0) / 4800 }]) -> TableSoundMix {
        TableSoundMix(decode: { clips[$0] }, files: { Array(clips.keys) }, work: { $0() }, now: { clock.ns })
    }

    private func render(_ mix: TableSoundMix, frames: Int, rate: Double = 48_000) -> [Float] {
        var out = [Float](repeating: 0, count: frames)
        out.withUnsafeMutableBufferPointer { _ = mix.mix(into: $0.baseAddress!, frames: frames, rate: rate) }
        return out
    }

    func testTheSwitchIsOnUnlessTheDefaultsSayOff() {
        let d = UserDefaults(suiteName: "TableSoundMixTests")!
        d.removePersistentDomain(forName: "TableSoundMixTests")
        XCTAssertTrue(TableSoundMix.isEnabled(d))
        d.set("off", forKey: "voiceSoundMix")
        XCTAssertFalse(TableSoundMix.isEnabled(d))
        d.set("on", forKey: "voiceSoundMix")
        XCTAssertTrue(TableSoundMix.isEnabled(d))
    }

    func testLiveOnlyWhileVoicesOutputRenders() {
        let clock = Clock()
        let mix = makeMix(clock)
        XCTAssertFalse(mix.isLive, "nothing rendered yet")
        _ = render(mix, frames: 480)
        XCTAssertTrue(mix.isLive)
        clock.advance(TableSoundMix.liveWindow + 0.01)
        XCTAssertFalse(mix.isLive, "voice's output stopped: the players again")
    }

    func testAClipNotDecodedYetIsRefusedAndDecodingStarts() {
        let clock = Clock()
        var started = 0
        let mix = TableSoundMix(decode: { _ in [0.5] }, files: { ["a"] }, work: { _ in started += 1 }, now: { clock.ns })
        XCTAssertFalse(mix.play(file: "a", volume: 1), "the caller plays it its old way")
        XCTAssertEqual(started, 1)
        mix.prepare()
        XCTAssertEqual(started, 1, "decoding once")
    }

    func testASoundIsAddedAtItsVolumeOnceAndThenDropped() {
        let clock = Clock()
        let mix = makeMix(clock)
        mix.prepare()
        XCTAssertTrue(mix.play(file: "a", volume: 0.5))
        let first = render(mix, frames: 240)
        XCTAssertEqual(first.first ?? 0, 0.25, accuracy: 1e-6)
        XCTAssertEqual(first.last ?? 0, 0.25, accuracy: 1e-6)
        let second = render(mix, frames: 480)
        XCTAssertEqual(second[239], 0.25, accuracy: 1e-6)
        XCTAssertEqual(second[240], 0, "the clip ended")
        XCTAssertEqual(mix.voiceCount, 0)
    }

    func testItAddsToWhatVoiceRendered() {
        let clock = Clock()
        let mix = makeMix(clock)
        mix.prepare()
        mix.play(file: "a", volume: 1)
        var out = [Float](repeating: 0.1, count: 4)
        out.withUnsafeMutableBufferPointer { _ = mix.mix(into: $0.baseAddress!, frames: 4, rate: 48_000) }
        XCTAssertEqual(out, [0.6, 0.6, 0.6, 0.6])
    }

    func testSixteenBitSamplesSaturateAndEveryChannelGetsTheSound() {
        let clock = Clock()
        let mix = makeMix(clock)
        mix.prepare()
        mix.play(file: "a", volume: 1)
        var out: [Int16] = [30000, 0, -100, -100]
        out.withUnsafeMutableBufferPointer { _ = mix.mix(into: $0.baseAddress!, frames: 2, channels: 2, rate: 48_000) }
        XCTAssertEqual(out[0], 32767, "saturated, not wrapped")
        XCTAssertEqual(out[1], 16383)
        XCTAssertEqual(out[2], 16283)
        XCTAssertEqual(out[3], 16283)
    }

    func testAnotherRateStepsThroughTheClipAtItsOwnPace() {
        let clock = Clock()
        let mix = makeMix(clock, clips: ["ramp": (0..<480).map(Float.init)])
        mix.prepare()
        mix.play(file: "ramp", volume: 1)
        let out = render(mix, frames: 4, rate: 24_000)
        XCTAssertEqual(out, [0, 2, 4, 6], "24 kHz: every other 48 kHz sample")
        XCTAssertEqual(render(mix, frames: 300, rate: 24_000)[239], 0, "the clip lasts its 10 ms at any rate")
    }

    func testTheTuneStartsWhereItEndsOnTimeAndOnlyOnce() throws {
        let clock = Clock()
        let mix = makeMix(clock)
        mix.prepare()
        let d = try XCTUnwrap(mix.startTune(file: "tune", endingIn: 0.05, volume: 1))
        XCTAssertEqual(d, 0.1, accuracy: 1e-9)
        let out = render(mix, frames: 1)
        XCTAssertEqual(out[0], 0.5, accuracy: 1e-6, "half of the 0.1 s tune left: it starts half way")
        _ = mix.startTune(file: "tune", endingIn: 0.1, volume: 1)
        XCTAssertEqual(mix.voiceCount, 1, "one tune at a time")
        XCTAssertEqual(render(mix, frames: 1)[0], 0, accuracy: 1e-6, "restarted from the top")
    }

    func testTheTuneFadesOutAndThenGoes() {
        let clock = Clock()
        let mix = makeMix(clock, clips: ["tune": [Float](repeating: 1, count: 48_000)])
        mix.prepare()
        _ = mix.startTune(file: "tune", endingIn: 1, volume: 1)
        mix.stopTune(fade: 0.01)
        let out = render(mix, frames: 960)
        XCTAssertLessThan(out[240], 0.8, "fading")
        XCTAssertEqual(out[600], 0, "faded out in 10 ms")
        XCTAssertFalse(mix.tunePlaying)
    }

    func testTheTunesVolumeChangesAtOnceAndAStopAtOnceIsSilence() {
        let clock = Clock()
        let mix = makeMix(clock, clips: ["tune": [Float](repeating: 1, count: 48_000)])
        mix.prepare()
        _ = mix.startTune(file: "tune", endingIn: 1, volume: 1)
        mix.setTuneVolume(0.25)
        XCTAssertEqual(render(mix, frames: 1)[0], 0.25)
        mix.stopTune(fade: 0)
        XCTAssertEqual(render(mix, frames: 1)[0], 0)
    }

    func testTooManySoundsDropTheOldestSoundNeverTheTune() {
        let clock = Clock()
        let mix = makeMix(clock)
        mix.prepare()
        _ = mix.startTune(file: "tune", endingIn: 0.1, volume: 1)
        for _ in 0..<(TableSoundMix.maxVoices + 3) { mix.play(file: "a", volume: 0.01) }
        XCTAssertEqual(mix.voiceCount, TableSoundMix.maxVoices)
        XCTAssertTrue(mix.tunePlaying)
    }

    func testTheBundlesSoundsDecodeToFortyEightKilohertzMono() throws {
        let card = try XCTUnwrap(TableSoundMix.decodeBundle("card-1"))
        XCTAssertGreaterThan(card.count, 1_000)
        XCTAssertLessThan(card.count, 48_000 * 3)
        XCTAssertGreaterThan(card.map(abs).max() ?? 0, 0.01, "not silence")
        let tune = try XCTUnwrap(TableSoundMix.decodeBundle(AudioTuneOutput.file))
        XCTAssertEqual(Double(tune.count) / 48_000, 30, accuracy: 1.5, "the bid clock's 30 s tune")
    }

    // MARK: - SoundPlayer's outputs

    @MainActor
    final class Recorder: SoundOutput {
        var played: [(String, Float)] = []
        func play(file: String, volume: Float) { played.append((file, volume)) }
    }

    @MainActor
    final class TuneRecorder: TuneOutput {
        var starts: [TimeInterval] = []
        var stops = 0
        var volume: Float?
        var timeLeft: TimeInterval? { starts.isEmpty ? nil : 7 }
        var duration: TimeInterval? { 30 }
        func start(endingIn remaining: TimeInterval, volume: Float) -> Bool { starts.append(remaining); return true }
        func setVolume(_ volume: Float) { self.volume = volume }
        func stop(fade: TimeInterval) { stops += 1 }
    }

    @MainActor
    func testSoundsGoToTheMixWhileVoiceRendersElseToThePlayers() {
        let clock = Clock()
        let mix = makeMix(clock)
        mix.prepare()
        let players = Recorder()
        let output = VoiceMixSoundOutput(mix: mix, fallback: players)
        output.play(file: "a", volume: 0.3)
        XCTAssertEqual(players.played.map(\.0), ["a"], "no call: the players")
        _ = render(mix, frames: 10)
        output.play(file: "a", volume: 0.3)
        XCTAssertEqual(players.played.count, 1)
        XCTAssertEqual(mix.voiceCount, 1, "in the call: voice's output")
        output.play(file: "unknown", volume: 0.3)
        XCTAssertEqual(players.played.map(\.0), ["a", "unknown"], "a clip the mix lacks: the players")
        XCTAssertEqual(output.mixed, 1)
        XCTAssertEqual(output.fellBack, 2)
    }

    @MainActor
    func testTheTuneMovesBetweenThePlayerAndTheMixAndKeepsItsEnd() {
        let clock = Clock()
        let mix = makeMix(clock, clips: ["tune": [Float](repeating: 1, count: 48_000 * 30)])
        mix.prepare()
        let player = TuneRecorder()
        var uptime: TimeInterval = 100
        let tune = VoiceMixTuneOutput(mix: mix, fallback: player, file: "tune", uptime: { uptime })

        XCTAssertTrue(tune.start(endingIn: 20, volume: 0.5))
        XCTAssertEqual(player.starts, [20], "no call: its own player")
        XCTAssertEqual(tune.timeLeft, 7, "the player's clock")

        _ = render(mix, frames: 10)
        XCTAssertTrue(tune.start(endingIn: 12, volume: 0.5))
        XCTAssertEqual(player.stops, 1, "the player stopped as the mix takes over")
        XCTAssertTrue(mix.tunePlaying)
        uptime += 2
        XCTAssertEqual(tune.timeLeft ?? 0, 10, accuracy: 1e-9, "end-aligned in the mix")
        XCTAssertEqual(tune.duration, 30)
        tune.setVolume(0.2)
        XCTAssertNil(player.volume, "the volume goes to the mix")

        tune.stop(fade: 0)
        XCTAssertFalse(mix.tunePlaying)
        XCTAssertNil(tune.timeLeft)
        tune.stop(fade: 0)
        XCTAssertEqual(player.stops, 1, "a second stop changes nothing")

        clock.advance(1)  // the call ended
        XCTAssertTrue(tune.start(endingIn: 5, volume: 0.5))
        XCTAssertEqual(player.starts, [20, 5], "back on its player")
    }
}
