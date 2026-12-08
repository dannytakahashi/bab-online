import AudioToolbox
import Foundation
@preconcurrency import WebRTC

/// A `SilentAudioDevice` whose samples flow, still without opening any audio (no audio unit,
/// no AVAudioSession): while recording it feeds WebRTC a 440 Hz tone (macOS: a tone of its own,
/// in syllables: `voice(frame:)`), and while playing it pulls
/// WebRTC's mixed playout every 10 ms and keeps its level, so a test hears what a call plays
/// (`VoiceVolumeSilenceTests`: what a player's volume at 0% plays).
final class ToneAudioDevice: SilentAudioDevice, @unchecked Sendable {
    static let frames = 480  // 10 ms at 48 kHz, mono
    private let levelLock = NSLock()
    private var delegate: RTCAudioDeviceDelegate?
    private var recorder: Thread?
    private var player: Thread?
    private var levels: [Double] = []
    /// The tone it records (Hz). iOS: 440 for every device, as before. macOS: each new device
    /// takes the next of `macTones`, so two ends of a call never send the same tone (`voice`).
    let frequency: Double
    #if os(macOS)
    /// Not multiples of each other, all well inside the Opus band.
    static let macTones: [Double] = [440, 620, 830, 1_070]
    nonisolated(unsafe) private static var made = 0
    #endif

    #if os(macOS)
    /// macOS: the tone speaks in syllables, as a voice does. With a steady tone (and with a tone
    /// gated in a fixed rhythm), one side of a steady call went silent within a second or two in
    /// about 4 calls of 10 (no hand-off at all), never on iOS: WebRTC's software echo canceller and
    /// noise suppressor, which run on the Mac only (iOS's voice processing is the audio unit's,
    /// which a test device never opens), took it for echo or noise (the likely cause). Here each
    /// syllable lasts 80 to 240 ms with 30 to 120 ms between, at random, and glides around the
    /// device's own tone, so nothing in it is stationary or follows the far end's. (2026-12-07:
    /// the uncorrected 10 ms sleep, fixed by `pace`, let a call's delay drift; a likely cause too.)
    private var syllable = (left: 0, on: false, start: 0)
    private var rng = SystemRandomNumberGenerator()

    /// The `frame`th 10 ms: its level and its frequency.
    private func voice(frame: Int) -> (amplitude: Double, frequency: Double) {
        if syllable.left <= 0 {
            syllable.on.toggle()
            syllable.left = syllable.on ? Int.random(in: 8...24, using: &rng) : Int.random(in: 3...12, using: &rng)
            syllable.start = frame
        }
        syllable.left -= 1
        guard syllable.on else { return (0, frequency) }
        let t = Double(frame - syllable.start) / 100
        return (0.3, frequency * (1 + 0.2 * sin(2 * Double.pi * 3 * t)))
    }
    #else
    /// iOS: a steady 0.3 at 440 Hz, as before.
    private func voice(frame: Int) -> (amplitude: Double, frequency: Double) { (0.3, frequency) }
    #endif

    override init() {
        #if os(macOS)
        frequency = Self.macTones[Self.made % Self.macTones.count]
        Self.made += 1
        #else
        frequency = 440
        #endif
        super.init()
    }

    /// The loudest 10 ms of playout (RMS, full scale 1) since the last `resetLevel`.
    var peakLevel: Double {
        levelLock.lock()
        defer { levelLock.unlock() }
        return levels.max() ?? 0
    }

    /// The mean of the 10 ms RMS levels since the last `resetLevel` (MacEchoProbeTests).
    var meanLevel: Double {
        levelLock.lock()
        defer { levelLock.unlock() }
        return levels.isEmpty ? 0 : levels.reduce(0, +) / Double(levels.count)
    }

    /// The mean of the 10 ms RMS levels pulled within these uptime ranges (MacEchoProbeTests).
    func meanLevel(in ranges: [ClosedRange<TimeInterval>]) -> Double {
        levelLock.lock()
        defer { levelLock.unlock() }
        let xs = timed.filter { t in ranges.contains { $0.contains(t.at) } }.map(\.rms)
        return xs.isEmpty ? 0 : xs.reduce(0, +) / Double(xs.count)
    }
    /// Every pull's level with its uptime (a probe's dump).
    var timedLevels: [(at: TimeInterval, rms: Double)] { levelLock.lock(); defer { levelLock.unlock() }; return timed }
    /// Every pull's level with its uptime (the last 60 s).
    private var timed: [(at: TimeInterval, rms: Double)] = []

    /// How many 10 ms pulls since the last `resetLevel`.
    var pulls: Int {
        levelLock.lock()
        defer { levelLock.unlock() }
        return levels.count
    }

    /// While true the device records nothing (no frame reaches WebRTC, so no audio packet is sent):
    /// a far end that sends no audio at all, as a muted web tab whose AudioContext is suspended.
    var recordsNothing: Bool {
        get { levelLock.lock(); defer { levelLock.unlock() }; return _recordsNothing }
        set { levelLock.lock(); _recordsNothing = newValue; levelLock.unlock() }
    }
    private var _recordsNothing = false

    func resetLevel() {
        levelLock.lock()
        levels = []
        levelLock.unlock()
    }

    override func initialize(with delegate: RTCAudioDeviceDelegate) -> Bool {
        levelLock.lock()
        self.delegate = delegate
        levelLock.unlock()
        return super.initialize(with: delegate)
    }

    override func terminateDevice() -> Bool {
        stopThreads()
        return super.terminateDevice()
    }

    override func startRecording() -> Bool {
        guard super.startRecording() else { return false }
        recorder?.cancel()
        let thread = Thread { [weak self] in self?.record() }
        thread.name = "ToneAudioDevice.record"
        recorder = thread
        thread.start()
        return true
    }

    override func stopRecording() -> Bool {
        recorder?.cancel()
        recorder = nil
        return super.stopRecording()
    }

    override func startPlayout() -> Bool {
        guard super.startPlayout() else { return false }
        player?.cancel()
        let thread = Thread { [weak self] in self?.play() }
        thread.name = "ToneAudioDevice.play"
        player = thread
        thread.start()
        return true
    }

    override func stopPlayout() -> Bool {
        player?.cancel()
        player = nil
        return super.stopPlayout()
    }

    private func stopThreads() {
        recorder?.cancel()
        player?.cancel()
        recorder = nil
        player = nil
    }

    private var currentDelegate: RTCAudioDeviceDelegate? {
        levelLock.lock()
        defer { levelLock.unlock() }
        return delegate
    }

    /// Waits for the next 10 ms on a fixed schedule from `start` (2026-12-07: a plain 10 ms sleep
    /// after each frame's work ran at about 64 frames a second on a loaded Mac, so a receiver's
    /// jitter buffer grew and a call's delay drifted past a second within half a minute).
    private static func pace(_ tick: inout Int, from start: TimeInterval) {
        tick += 1
        let wait = start + Double(tick) * 0.01 - ProcessInfo.processInfo.systemUptime
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
    }

    /// The tone, 10 ms at a time, on this one thread (WebRTC expects one recording thread).
    private func record() {
        var samples = [Int16](repeating: 0, count: Self.frames)
        var phase = 0.0
        var sampleTime = 0.0
        var frame = 0
        let start = ProcessInfo.processInfo.systemUptime
        var tick = 0
        while !Thread.current.isCancelled {
            let (amplitude, frequency) = voice(frame: frame)
            let step = 2 * Double.pi * frequency / 48_000
            for i in 0..<Self.frames {
                samples[i] = Int16(amplitude * 32_767 * sin(phase))
                phase += step
            }
            frame += 1
            if let delegate = currentDelegate, !recordsNothing {
                var flags = AudioUnitRenderActionFlags()
                var stamp = AudioTimeStamp()
                stamp.mSampleTime = sampleTime
                stamp.mFlags = .sampleTimeValid
                samples.withUnsafeMutableBytes { raw in
                    var list = AudioBufferList(mNumberBuffers: 1,
                                               mBuffers: AudioBuffer(mNumberChannels: 1,
                                                                     mDataByteSize: UInt32(raw.count),
                                                                     mData: raw.baseAddress))
                    _ = delegate.deliverRecordedData(&flags, &stamp, 1, UInt32(Self.frames), &list, nil, nil)
                }
            }
            sampleTime += Double(Self.frames)
            Self.pace(&tick, from: start)
        }
    }

    /// WebRTC's playout, 10 ms at a time; each pull's RMS is kept.
    private func play() {
        var samples = [Int16](repeating: 0, count: Self.frames)
        var sampleTime = 0.0
        let start = ProcessInfo.processInfo.systemUptime
        var tick = 0
        while !Thread.current.isCancelled {
            if let delegate = currentDelegate {
                var flags = AudioUnitRenderActionFlags()
                var stamp = AudioTimeStamp()
                stamp.mSampleTime = sampleTime
                stamp.mFlags = .sampleTimeValid
                let rms: Double = samples.withUnsafeMutableBytes { raw in
                    var list = AudioBufferList(mNumberBuffers: 1,
                                               mBuffers: AudioBuffer(mNumberChannels: 1,
                                                                     mDataByteSize: UInt32(raw.count),
                                                                     mData: raw.baseAddress))
                    _ = delegate.getPlayoutData(&flags, &stamp, 0, UInt32(Self.frames), &list)
                    let ints = raw.bindMemory(to: Int16.self)
                    let sum = ints.reduce(0.0) { $0 + Double($1) * Double($1) }
                    return (sum / Double(ints.count)).squareRoot() / 32_768
                }
                levelLock.lock()
                levels.append(rms)
                timed.append((ProcessInfo.processInfo.systemUptime, rms))
                if timed.count > 6_000 { timed.removeFirst(timed.count - 6_000) }
                levelLock.unlock()
            }
            sampleTime += Double(Self.frames)
            Self.pace(&tick, from: start)
        }
    }
}
