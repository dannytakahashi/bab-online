#if os(macOS)
import AVFoundation
import AudioToolbox
import Combine
import XCTest
@preconcurrency import WebRTC
@testable import BAB_Online

/// What a Mac on its speakers sends of the far end and of its own table sounds (owner
/// 2026-12-07: "when unmuted while I'm on the mac client people hear an echo (the mic picking up
/// the games sounds and other speakers)"; docs/claude/voice.md "macOS echo").
///
/// A real in-process call: amy is the Mac, on `EchoAudioDevice`, a room in a test device: her
/// microphone hears, 40 ms late and at -6 dB, everything her speaker plays, i.e. WebRTC's playout
/// (bob's voice) and, when on, the app's table sounds (the bundle's own card / trick / turn
/// files at the volumes the app's `SoundPlayer` hands its players). WebRTC's audio processing
/// (echo canceller, noise suppressor, gain control) runs on her recording as it does behind the
/// Mac's real audio module: it is the factory's, not the device's. bob, on `ToneAudioDevice`,
/// talks in syllables and his playout is what amy sends.
///
/// Measured: bob's voice is in WebRTC's echo reference, so it comes back attenuated; the table
/// sounds are not, so they go out as the microphone heard them, and the ducking lowers them.
/// What this cannot model: a real speaker and microphone (distortion at high volume, the room,
/// AudioDeviceMac's real buffer delays), which only a Mac with speakers can show.
@MainActor
final class MacEchoProbeTests: XCTestCase {
    final class Wire {
        var offers: [RTCSessionDescription] = []
        var answers: [RTCSessionDescription] = []
    }

    private var managers: [VoiceChatManager] = []

    override func tearDown() async throws {
        for m in managers { m.shutdown() }
        managers = []
    }

    private func waitUntil(_ what: String, timeout: TimeInterval = 15, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { return XCTFail("timed out: \(what)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private func sleep(_ s: Double) async throws { try await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }

    private static func db(_ x: Double) -> String { x <= 0 ? "-inf" : String(format: "%.1f dBFS", 20 * log10(x)) }

    /// One loop of a trick's sounds as the app plays them (`SoundPlayer` with this mic state on
    /// the speakers): four cards 0.6 s apart, the trick, then my turn's chime; 3 s, 48 kHz mono.
    private func tableLoop(micLive: Bool) throws -> (samples: [Float], volumes: [Float]) {
        let suite = "MacEchoProbe-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        final class FixedOutput: MacOutputWatch {
            func current() -> SoundEchoPolicy.Output { .speakers }
            func start(_ changed: @escaping @MainActor () -> Void) {}
            func stop() {}
        }
        let duck = MacSoundDuck(micLive: Just(micLive).eraseToAnyPublisher(), watch: FixedOutput())
        let out = RecordingOutput()
        var t = 0.0
        let player = SoundPlayer(output: out, session: InertSoundSession(), defaults: defaults,
                                 isAppActive: { true }, isVoiceActive: { true }, ducking: duck, now: { t })
        let plan: [(SoundKind, Double)] = [(.card, 0), (.card, 0.6), (.card, 1.2), (.card, 1.8), (.trick, 2.2), (.turn, 2.6)]
        var loop = [Float](repeating: 0, count: 3 * 48_000)
        var volumes: [Float] = []
        for (kind, at) in plan {
            t += 1
            let file = try XCTUnwrap(player.playIfAllowed(kind))
            let volume = try XCTUnwrap(out.played.last?.volume)
            volumes.append(volume)
            let samples = try Self.decode(file)
            let start = Int(at * 48_000)
            for (i, s) in samples.enumerated() where start + i < loop.count { loop[start + i] += s * volume }
        }
        return (loop, volumes)
    }

    /// A bundle sound (the test host is the app) as 48 kHz mono floats.
    private static func decode(_ name: String) throws -> [Float] {
        let url = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "m4a"), name)
        let file = try AVAudioFile(forReading: url)
        let source = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: source)
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false))
        let converter = try XCTUnwrap(AVAudioConverter(from: file.processingFormat, to: format))
        let capacity = AVAudioFrameCount(Double(source.frameLength) * 48_000 / file.processingFormat.sampleRate) + 1024
        let target = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity))
        var given = false
        var error: NSError?
        converter.convert(to: target, error: &error) { _, status in
            if given { status.pointee = .endOfStream; return nil }
            given = true
            status.pointee = .haveData
            return source
        }
        if let error { throw error }
        return Array(UnsafeBufferPointer(start: target.floatChannelData![0], count: Int(target.frameLength)))
    }

    /// One short call (in-process calls on the Mac drift after half a minute: the far end's
    /// playout stops following the sender, so every condition gets a fresh call). amy, the Mac,
    /// on `EchoAudioDevice`; bob on `ToneAudioDevice`, talking only when `bobTalks`.
    private func call(_ setUp: (EchoAudioDevice, ToneAudioDevice) -> Void,
                      ready: (EchoAudioDevice, ToneAudioDevice) -> Bool) async throws -> (EchoAudioDevice, ToneAudioDevice, [VoiceChatManager]) {
        let wa = Wire(), wb = Wire()
        let da = EchoAudioDevice(), db = ToneAudioDevice()
        setUp(da, db)
        var amyRef: VoiceChatManager?, bobRef: VoiceChatManager?
        var amyCandidates: [RTCIceCandidate] = []
        var bobHasOffer = false
        let amy = VoiceChatManager.silent(sendOffer: { _, sdp, _ in wa.offers.append(sdp) },
                                          sendIceCandidate: { _, c in
                                              if bobHasOffer { bobRef?.handleIceCandidate(fromSocketId: "A", candidate: c) }
                                              else { amyCandidates.append(c) }
                                          },
                                          audioDevice: da)
        let bob = VoiceChatManager.silent(sendAnswer: { _, sdp in wb.answers.append(sdp) },
                                          sendIceCandidate: { _, c in amyRef?.handleIceCandidate(fromSocketId: "B", candidate: c) },
                                          audioDevice: db)
        amyRef = amy
        bobRef = bob
        managers += [amy, bob]  // tearDown ends them if a wait fails
        try await amy.initialize()
        try await bob.initialize()
        amy.unmute()  // the Mac's microphone is live
        bob.unmute()
        try await waitUntil("both unmuted") { !amy.isSelfMuted && !bob.isSelfMuted }
        amy.connectToPeer("B", username: "bob")
        try await waitUntil("amy's offer") { wa.offers.count == 1 }
        bob.handleOffer(fromSocketId: "A", offer: wa.offers[0], username: "amy")
        bobHasOffer = true
        for c in amyCandidates { bob.handleIceCandidate(fromSocketId: "A", candidate: c) }
        try await waitUntil("bob's answer") { wb.answers.count == 1 }
        amy.handleAnswer(fromSocketId: "B", answer: wb.answers[0])
        try await waitUntil("audio flows") { ready(da, db) }
        return (da, db, [amy, bob])
    }

    private func end(_ managers: [VoiceChatManager]) async throws {
        for m in managers { m.shutdown() }
        try await sleep(0.3)
    }

    /// The far end: bob talks, amy (the Mac) is quiet and hears her speaker. (mic, sent)
    private func farEnd() async throws -> (mic: Double, sent: Double, played: Double) {
        let (da, db, managers) = try await call({ _, _ in }, ready: { da, _ in da.playoutPeak > 0.02 })
        try await sleep(4)  // the canceller converges
        da.resetLevels(); db.resetLevel()
        try await sleep(3)
        let r = (da.micMean, db.meanLevel, da.playoutMean)
        try await end(managers)
        return r
    }

    /// The table sounds while amy talks in phrases (bob quiet): the level bob gets in her pauses
    /// and during her phrases; nil when the call did not carry her phrases (pauses not quieter).
    private func table(_ loop: [Float]) async throws -> (pause: Double, phrase: Double, mic: Double)? {
        let (da, db, managers) = try await call({ da, db in
            db.recordsNothing = true
            da.talkingSince = ProcessInfo.processInfo.systemUptime
            da.table = loop
        }, ready: { _, db in db.peakLevel > 0.01 })
        try await sleep(3)
        let from = ProcessInfo.processInfo.systemUptime
        da.resetLevels()
        try await sleep(6)
        let to = ProcessInfo.processInfo.systemUptime
        let pauses = da.pauses(from: from, to: to)
        let phrases = da.phrases(from: from, to: to)
        let r = (db.meanLevel(in: pauses), db.meanLevel(in: phrases), da.micMean)
        try await end(managers)
        let valid = r.1 > 0.005 && r.0 < r.1 * 0.5
        print("[MacEchoProbe] table call: pauses \(Self.db(r.0)), phrases \(Self.db(r.1)), mic \(Self.db(r.2)), pulls \(db.pulls)\(valid ? "" : " (dropped)")")
        return valid ? r : nil
    }

    func testTheFarEndIsCancelledAndTheTableSoundsAreDucked() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BAB_ECHO_PROBE"] == "1", "opt-in: TEST_RUNNER_BAB_ECHO_PROBE=1")
        let before = try tableLoop(micLive: false)
        let after = try tableLoop(micLive: true)
        XCTAssertEqual(after.volumes.map { $0 / SoundEchoPolicy.duckedGain }, before.volumes, "the app's volumes, ducked")

        var far: [(mic: Double, sent: Double, played: Double)] = []
        for _ in 0..<2 { far.append(try await farEnd()) }

        var results: [String: [(pause: Double, phrase: Double, mic: Double)]] = [:]
        var dropped = 0
        for name in ["before", "after", "after", "before"] {
            var got: (pause: Double, phrase: Double, mic: Double)?
            for _ in 0..<3 where got == nil {
                got = try await table(name == "before" ? before.samples : after.samples)
                if got == nil { dropped += 1 }
            }
            if let got { results[name, default: []].append(got) }
        }
        func mean(_ xs: [Double]) -> Double { xs.reduce(0, +) / Double(max(xs.count, 1)) }
        let b = (pause: mean(results["before", default: []].map(\.pause)), phrase: mean(results["before", default: []].map(\.phrase)))
        let a = (pause: mean(results["after", default: []].map(\.pause)), phrase: mean(results["after", default: []].map(\.phrase)))

        let report = """
        [MacEchoProbe] mean RMS (full scale 1); the room: the speaker heard at -6 dB, 40 ms late
        far end (bob talks, the Mac quiet): \(far.map { "speaker \(Self.db($0.played)), mic \(Self.db($0.mic)), sent \(Self.db($0.sent))" }.joined(separator: "; "))
        table sounds, the Mac talking in 1 s phrases, sent in her pauses (her phrases):
          before (as today, volumes \(before.volumes)): \(Self.db(b.pause)) (\(Self.db(b.phrase))) \(results["before", default: []].map { Self.db($0.pause) })
          after (ducked x\(SoundEchoPolicy.duckedGain)): \(Self.db(a.pause)) (\(Self.db(a.phrase))) \(results["after", default: []].map { Self.db($0.pause) })
          after vs before: \(String(format: "%.1f", 20 * log10(max(a.pause, 1e-9) / max(b.pause, 1e-9)))) dB; calls dropped as broken: \(dropped)
        """
        print(report)
        add(XCTAttachment(string: report))

        // AEC3 converges at its own pace, slowest in the process's first call: in the tart VM the
        // first call was 15 dB down after 4 s in one run and 3.6 dB in the next, the second 37 and
        // 48 dB (2026-12-07). So no call sends more than the microphone heard, and the best is
        // fully down.
        for f in far {
            XCTAssertGreaterThan(f.mic, 0.005, "the microphone heard the far end")
            XCTAssertLessThan(f.sent, f.mic, "WebRTC's canceller never adds to the far end")
        }
        XCTAssertLessThan(far.map { $0.sent / $0.mic }.min() ?? 1, 0.1, "WebRTC's canceller takes the far end out (it is in its reference): at least 20 dB down once converged")
        XCTAssertEqual(results["before"]?.count, 2)
        XCTAssertEqual(results["after"]?.count, 2)
        XCTAssertGreaterThan(b.pause, 0.0003, "the table sounds went out: nothing cancels them")
        XCTAssertLessThan(a.pause, b.pause * 0.5, "ducked, less of them goes out")
    }
}

/// The Mac's speaker and microphone in one room: one I/O thread (as an audio unit's) pulls
/// WebRTC's playout every 10 ms and records what a microphone `delayFrames` x 10 ms later hears
/// of it at `echoGain`, plus the table sounds (`table`, looped, through the same speaker).
final class EchoAudioDevice: SilentAudioDevice, @unchecked Sendable {
    static let frames = 480
    let echoGain: Float = 0.5
    let delayFrames = 4

    private let lock = NSLock()
    private var delegate: RTCAudioDeviceDelegate?
    private var thread: Thread?
    private var _table: [Float]?
    private var tablePos = 0
    private var mic: [Double] = []
    private var played: [Double] = []

    /// The Mac's player talking from this uptime on (nil: quiet): phrases of `phrase` s with as
    /// long a pause after each, syllables of a 1 kHz tone at 0.1 (about 26 dB over the table sounds
    /// the microphone hears).
    var talkingSince: TimeInterval? {
        get { lock.lock(); defer { lock.unlock() }; return _talkingSince }
        set { lock.lock(); _talkingSince = newValue; lock.unlock() }
    }
    private var _talkingSince: TimeInterval?
    static let phrase: TimeInterval = 1

    /// The phrases in [from, to], trimmed as `pauses`.
    func phrases(from: TimeInterval, to: TimeInterval, lead: TimeInterval = 0.3, tail: TimeInterval = 0.1) -> [ClosedRange<TimeInterval>] {
        guard let since = talkingSince else { return [] }
        return pauses(from: from, to: to, lead: lead, tail: tail, offset: -Self.phrase, since: since)
    }

    /// The pauses between phrases in [from, to], each trimmed by `lead` at its start (the call's
    /// delay) and `tail` at its end.
    func pauses(from: TimeInterval, to: TimeInterval, lead: TimeInterval = 0.3, tail: TimeInterval = 0.1) -> [ClosedRange<TimeInterval>] {
        guard let since = talkingSince else { return [from...to] }
        return pauses(from: from, to: to, lead: lead, tail: tail, offset: 0, since: since)
    }

    private func pauses(from: TimeInterval, to: TimeInterval, lead: TimeInterval, tail: TimeInterval,
                        offset: TimeInterval, since: TimeInterval) -> [ClosedRange<TimeInterval>] {
        let since = since + offset
        var out: [ClosedRange<TimeInterval>] = []
        var k = max(0, floor((from - since) / (2 * Self.phrase)))
        while true {
            let a = since + k * 2 * Self.phrase + Self.phrase + lead, b = since + (k + 1) * 2 * Self.phrase - tail
            if a > to { break }
            if b > from, a < b { out.append(max(a, from)...min(b, to)) }
            k += 1
        }
        return out
    }

    var table: [Float]? {
        get { lock.lock(); defer { lock.unlock() }; return _table }
        set { lock.lock(); _table = newValue; tablePos = 0; lock.unlock() }
    }

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    var micMean: Double { locked { mic.isEmpty ? 0 : mic.reduce(0, +) / Double(mic.count) } }
    var playoutMean: Double { locked { played.isEmpty ? 0 : played.reduce(0, +) / Double(played.count) } }
    var playoutPeak: Double { locked { played.max() ?? 0 } }
    func resetLevels() { locked { mic = []; played = [] } }
    /// Every recorded frame's level with its uptime (a probe's dump).
    var micTimeline: [(at: TimeInterval, rms: Double)] { locked { micTimed } }
    private var micTimed: [(at: TimeInterval, rms: Double)] = []

    override func initialize(with delegate: RTCAudioDeviceDelegate) -> Bool {
        locked { self.delegate = delegate }
        return super.initialize(with: delegate)
    }

    override func terminateDevice() -> Bool {
        locked { thread?.cancel(); thread = nil }
        return super.terminateDevice()
    }

    override func startPlayout() -> Bool { defer { ensureThread() }; return super.startPlayout() }
    override func startRecording() -> Bool { defer { ensureThread() }; return super.startRecording() }

    private func ensureThread() {
        let t: Thread? = locked {
            guard thread == nil else { return nil }
            let t = Thread { [weak self] in self?.run() }
            t.name = "EchoAudioDevice.io"
            thread = t
            return t
        }
        t?.start()
    }

    private static func rms(_ xs: [Float]) -> Double {
        (xs.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(xs.count)).squareRoot()
    }

    private func run() {
        var out = [Int16](repeating: 0, count: Self.frames)
        var input = [Int16](repeating: 0, count: Self.frames)
        var delay: [[Float]] = Array(repeating: [Float](repeating: 0, count: Self.frames), count: delayFrames)
        var sampleTime = 0.0
        let start = Date()
        var tick = 0
        while !Thread.current.isCancelled {
            guard let delegate = locked({ delegate }) else { break }
            var speaker = [Float](repeating: 0, count: Self.frames)
            if isPlaying {
                var flags = AudioUnitRenderActionFlags()
                var stamp = AudioTimeStamp()
                stamp.mSampleTime = sampleTime
                stamp.mFlags = .sampleTimeValid
                out.withUnsafeMutableBytes { raw in
                    var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(raw.count), mData: raw.baseAddress))
                    _ = delegate.getPlayoutData(&flags, &stamp, 0, UInt32(Self.frames), &list)
                }
                for i in 0..<Self.frames { speaker[i] = Float(out[i]) / 32_768 }
                let r = Self.rms(speaker)
                locked { played.append(r) }
            }
            // the table sounds come out of the same speaker
            locked {
                if let table = _table {
                    for i in 0..<Self.frames { speaker[i] += table[(tablePos + i) % table.count] }
                    tablePos = (tablePos + Self.frames) % table.count
                }
            }
            delay.append(speaker)
            var heard = delay.removeFirst().map { $0 * echoGain }
            if let since = talkingSince, ProcessInfo.processInfo.systemUptime - since >= 0,
               (ProcessInfo.processInfo.systemUptime - since).truncatingRemainder(dividingBy: 2 * Self.phrase) < Self.phrase,
               tick % 25 < 15 {
                for i in 0..<Self.frames { heard[i] += 0.1 * Float(sin(2 * Double.pi * 1_000 * (sampleTime + Double(i)) / 48_000)) }
            }
            if isRecording {
                for i in 0..<Self.frames { input[i] = Int16(max(-1, min(1, heard[i])) * 32_767) }
                let r = Self.rms(heard)
                locked { mic.append(r); micTimed.append((ProcessInfo.processInfo.systemUptime, r)) }
                var flags = AudioUnitRenderActionFlags()
                var stamp = AudioTimeStamp()
                stamp.mSampleTime = sampleTime
                stamp.mFlags = .sampleTimeValid
                input.withUnsafeMutableBytes { raw in
                    var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(raw.count), mData: raw.baseAddress))
                    _ = delegate.deliverRecordedData(&flags, &stamp, 1, UInt32(Self.frames), &list, nil, nil)
                }
            }
            sampleTime += Double(Self.frames)
            tick += 1
            let next = start.addingTimeInterval(Double(tick) * 0.01)
            let wait = next.timeIntervalSinceNow
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        }
    }
}
#endif

