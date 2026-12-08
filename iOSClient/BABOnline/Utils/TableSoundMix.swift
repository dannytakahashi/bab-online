import AVFoundation
import Foundation
import os

/// The table sounds and the bid tune played inside voice's own output during a call (owner
/// 2026-12-07: "the goal is the phone's behaviour, with no echo and the game sounds still
/// audible"; docs/claude/voice.md "Table sounds in voice's output"). Apple's voice processing
/// cancels what its own output plays (the reference); an AVAudioPlayer beside it is "other
/// audio", ducked and outside the reference, so a speaker sends it back into the microphone.
/// So while voice's output renders, `SoundPlayer` hands its sounds here and the output adds
/// them to WebRTC's playout: the Mac's `EngineVoiceIO`, iOS's VoiceProcessingIO render
/// callback (`VoiceMixHook`). With no call nothing renders (`isLive` false) and the
/// AVAudioPlayers play as before (iOS: the ambient session, the silent switch, music mixing).
///
/// Clips are decoded once to 48 kHz mono floats (`prepare`, on `SoundQueue`) and never freed;
/// the audio thread only reads them. Voices are changed under a lock the audio thread only
/// tries (`mix` skips the sounds for one buffer rather than wait).
final class TableSoundMix: @unchecked Sendable {
    static let shared = TableSoundMix()
    static let rate: Double = 48_000
    /// Voice's output rendered within this: sounds go to the mix.
    static let liveWindow: TimeInterval = 0.25
    static let maxVoices = 16

    /// On unless the defaults say `voiceSoundMix` = `off` (an A/B with the players beside
    /// voice: `-voiceSoundMix off` at launch, or `defaults write`).
    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: "voiceSoundMix") != "off"
    }

    private struct Voice {
        var clip: UnsafeBufferPointer<Float>
        var pos: Double
        var gain: Float
        var target: Float
        /// Gain change per output sample toward `target` (0: at once).
        var step: Float
        var tune: Bool
        /// Removed once the gain reaches 0 (a fading stop).
        var stopping: Bool
    }

    private struct State {
        var voices: [Voice] = []
        init() { voices.reserveCapacity(TableSoundMix.maxVoices) }
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let clipsLock = NSLock()
    private var clips: [String: UnsafeBufferPointer<Float>] = [:]
    private var loading = false
    /// `DispatchTime.now().uptimeNanoseconds` of the last mix (0: never). A lock the audio
    /// thread only tries (iOS 17 has no Synchronization atomics).
    private let lastMix = OSAllocatedUnfairLock<UInt64>(initialState: 0)
    private let decode: @Sendable (String) -> [Float]?
    private let work: @Sendable (@escaping @Sendable () -> Void) -> Void
    private let files: @Sendable () -> [String]
    private let now: @Sendable () -> UInt64

    init(decode: @escaping @Sendable (String) -> [Float]? = { TableSoundMix.decodeBundle($0) },
         files: @escaping @Sendable () -> [String] = { Array(Set(SoundKind.allCases.flatMap(\.files))) + [AudioTuneOutput.file] },
         work: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void = { SoundQueue.queue.async(execute: $0) },
         now: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }) {
        self.decode = decode
        self.files = files
        self.work = work
        self.now = now
    }

    // MARK: - Main side

    /// Voice's output is rendering now.
    var isLive: Bool {
        let last = lastMix.withLock { $0 }
        return last > 0 && now() &- last < UInt64(Self.liveWindow * 1e9)
    }

    /// Decodes every clip (once, on `work`).
    func prepare() {
        clipsLock.lock()
        let start = !loading && clips.isEmpty
        if start { loading = true }
        clipsLock.unlock()
        guard start else { return }
        let names = files()
        work { [self] in
            var decoded: [String: UnsafeBufferPointer<Float>] = [:]
            for name in names {
                guard let samples = decode(name), !samples.isEmpty else { continue }
                let buffer = UnsafeMutableBufferPointer<Float>.allocate(capacity: samples.count)
                _ = buffer.initialize(from: samples)
                decoded[name] = UnsafeBufferPointer(buffer)
            }
            clipsLock.lock()
            clips.merge(decoded) { old, _ in old }
            loading = false
            clipsLock.unlock()
        }
    }

    private func clip(_ file: String) -> UnsafeBufferPointer<Float>? {
        clipsLock.lock()
        defer { clipsLock.unlock() }
        return clips[file]
    }

    /// The clip's length (s), nil until decoded.
    func duration(_ file: String) -> TimeInterval? {
        clip(file).map { Double($0.count) / Self.rate }
    }

    /// Plays `file` once at `volume`. False when it is not decoded yet (decoding starts: the
    /// caller plays it its old way this time).
    @discardableResult
    func play(file: String, volume: Float) -> Bool {
        guard let clip = clip(file) else { prepare(); return false }
        state.withLock { s in
            if s.voices.count >= Self.maxVoices, let oldest = s.voices.firstIndex(where: { !$0.tune }) {
                s.voices.remove(at: oldest)
            }
            s.voices.append(Voice(clip: clip, pos: 0, gain: volume, target: volume, step: 0, tune: false, stopping: false))
        }
        return true
    }

    /// Starts the tune (one at a time) at `duration - remaining`, so it ends in `remaining` s.
    /// Its duration, or nil when not decoded yet.
    func startTune(file: String, endingIn remaining: TimeInterval, volume: Float) -> TimeInterval? {
        guard let clip = clip(file) else { prepare(); return nil }
        let duration = Double(clip.count) / Self.rate
        let from = max(0, duration - remaining) * Self.rate
        state.withLock { s in
            s.voices.removeAll { $0.tune }
            s.voices.append(Voice(clip: clip, pos: from, gain: volume, target: volume, step: 0, tune: true, stopping: false))
        }
        return duration
    }

    func setTuneVolume(_ volume: Float) {
        state.withLock { s in
            for i in s.voices.indices where s.voices[i].tune && !s.voices[i].stopping {
                s.voices[i].target = volume
                s.voices[i].gain = volume
                s.voices[i].step = 0
            }
        }
    }

    /// Fades the tune out over `fade` s, then drops it (0: at once).
    func stopTune(fade: TimeInterval) {
        state.withLock { s in
            guard fade > 0 else { s.voices.removeAll { $0.tune }; return }
            for i in s.voices.indices where s.voices[i].tune {
                s.voices[i].target = 0
                s.voices[i].stopping = true
                s.voices[i].step = s.voices[i].gain / Float(fade * Self.rate)
            }
        }
    }

    /// For tests: voices playing (tune included).
    var voiceCount: Int { state.withLock { $0.voices.count } }
    var tunePlaying: Bool { state.withLock { $0.voices.contains { $0.tune } } }

    // MARK: - The audio thread

    /// Adds the playing sounds to `out` (`frames` frames of `channels` interleaved floats at
    /// `rate`). True when anything was added.
    @discardableResult
    func mix(into out: UnsafeMutablePointer<Float>, frames: Int, channels: Int = 1, rate: Double) -> Bool {
        mixFrames(frames, rate: rate) { i, sample in
            for c in 0..<channels { out[i * channels + c] += sample }
        }
    }

    /// The same for 16-bit samples (saturated).
    @discardableResult
    func mix(into out: UnsafeMutablePointer<Int16>, frames: Int, channels: Int = 1, rate: Double) -> Bool {
        mixFrames(frames, rate: rate) { i, sample in
            for c in 0..<channels {
                let v = Float(out[i * channels + c]) + sample * 32767
                out[i * channels + c] = Int16(max(-32768, min(32767, v)))
            }
        }
    }

    private func mixFrames(_ frames: Int, rate: Double, _ add: (Int, Float) -> Void) -> Bool {
        let t = now()
        _ = lastMix.withLockIfAvailable { $0 = t }
        guard frames > 0, rate > 0 else { return false }
        let ratio = Self.rate / rate
        let stepScale = Float(ratio)
        let added = state.withLockIfAvailable { s -> Bool in
            guard !s.voices.isEmpty else { return false }
            for v in s.voices.indices {
                var voice = s.voices[v]
                let count = voice.clip.count
                for i in 0..<frames {
                    let index = Int(voice.pos)
                    guard index < count else { break }
                    add(i, voice.clip[index] * voice.gain)
                    voice.pos += ratio
                    if voice.step > 0 {
                        let delta = voice.step * stepScale
                        voice.gain = voice.gain > voice.target ? max(voice.target, voice.gain - delta) : min(voice.target, voice.gain + delta)
                        if voice.gain == voice.target { voice.step = 0 }
                    }
                }
                s.voices[v] = voice
            }
            s.voices.removeAll { Int($0.pos) >= $0.clip.count || ($0.stopping && $0.gain <= 0) }
            return true
        }
        return added ?? false
    }

    // MARK: - Decoding

    /// A bundle sound as 48 kHz mono floats.
    static func decodeBundle(_ name: String) -> [Float]? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "m4a"),
              let file = try? AVAudioFile(forReading: url),
              let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: source)) != nil,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: file.processingFormat, to: format) else { return nil }
        let capacity = AVAudioFrameCount(Double(source.frameLength) * rate / file.processingFormat.sampleRate) + 1024
        guard let target = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var given = false
        var error: NSError?
        converter.convert(to: target, error: &error) { _, status in
            if given { status.pointee = .endOfStream; return nil }
            given = true
            status.pointee = .haveData
            return source
        }
        guard error == nil, let data = target.floatChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(target.frameLength)))
    }
}

/// `SoundPlayer`'s sounds: into voice's output while it renders (`TableSoundMix`), else the
/// app's players as before.
@MainActor
final class VoiceMixSoundOutput: SoundOutput {
    private let mix: TableSoundMix
    private let fallback: SoundOutput
    /// For tests and the log: sounds played in the mix / by the fallback.
    private(set) var mixed = 0, fellBack = 0

    init(mix: TableSoundMix = .shared, fallback: SoundOutput) {
        self.mix = mix
        self.fallback = fallback
    }

    func play(file: String, volume: Float) {
        if mix.isLive, mix.play(file: file, volume: volume) {
            mixed += 1
            return
        }
        fellBack += 1
        fallback.play(file: file, volume: volume)
    }
}

/// The bid tune the same way: started in the mix while voice's output renders, else by its own
/// player; it stays where it started until stopped (the clock restarts it often).
@MainActor
final class VoiceMixTuneOutput: TuneOutput {
    private let mix: TableSoundMix
    private let fallback: TuneOutput
    private let file: String
    private let uptime: () -> TimeInterval
    private(set) var inMix = false
    private var endsAt: TimeInterval?
    private var mixDuration: TimeInterval?

    init(mix: TableSoundMix = .shared, fallback: TuneOutput, file: String = AudioTuneOutput.file,
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.mix = mix
        self.fallback = fallback
        self.file = file
        self.uptime = uptime
    }

    var duration: TimeInterval? { inMix ? mixDuration : (fallback.duration ?? mix.duration(file)) }

    var timeLeft: TimeInterval? {
        guard inMix else { return fallback.timeLeft }
        guard let end = endsAt else { return nil }
        let left = end - uptime()
        return left > 0 ? left : nil
    }

    func start(endingIn remaining: TimeInterval, volume: Float) -> Bool {
        if mix.isLive, let d = mix.startTune(file: file, endingIn: remaining, volume: volume) {
            if !inMix { fallback.stop(fade: 0) }
            inMix = true
            mixDuration = d
            endsAt = uptime() + min(remaining, d)
            return true
        }
        if inMix { mix.stopTune(fade: 0) }
        inMix = false
        endsAt = nil
        return fallback.start(endingIn: remaining, volume: volume)
    }

    func setVolume(_ volume: Float) {
        if inMix { mix.setTuneVolume(volume) } else { fallback.setVolume(volume) }
    }

    func stop(fade: TimeInterval) {
        if inMix {
            guard endsAt != nil else { return }
            endsAt = nil
            mix.stopTune(fade: fade)
        } else {
            fallback.stop(fade: fade)
        }
    }
}
