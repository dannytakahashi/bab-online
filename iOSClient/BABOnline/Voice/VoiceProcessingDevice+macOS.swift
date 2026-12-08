#if os(macOS)
import AVFoundation
import CoreAudio
import Foundation
import Synchronization
@preconcurrency import WebRTC

/// Apple's voice processing on the Mac (owner 2026-12-07: people heard their own voices back
/// from a MacBook on its built-in speakers; docs/claude/voice.md "macOS echo"). WebRTC M140's
/// macOS audio module (AudioDeviceMac) opens the HAL devices with no voice processing, so only
/// WebRTC's software canceller (AEC3) stood between the speakers and the microphone. iOS gets
/// Apple's VoiceProcessingIO unit from WebRTC's own iOS module; the macOS slice has none, but
/// it takes a custom `RTCAudioDevice` (the bridging header declares the protocol), so the app's
/// manager plays and records through this device: one AVAudioEngine whose input node has
/// `setVoiceProcessingEnabled(true)`. WebRTC's playout renders through that same engine, so
/// the far end's voices are the canceller's reference, as in FaceTime. WebRTC's own audio
/// processing (AEC3, noise suppression, gain control) still runs after it, as it did before,
/// and is the whole canceller again when voice processing cannot start.
///
/// Modes (`MacVoiceIOPlan`): voice processing when the call records, the microphone is allowed
/// and there is one; the plain input (WebRTC's canceller alone, as before) when voice
/// processing fails to start; output only while nothing records, the microphone is not allowed
/// yet (no prompt at a call's start: the first unmute asks, then `microphoneAllowed()`), or
/// there is no input device. Every start binds the default devices of that moment, and a call
/// rebind (`VoiceChatManager.rebindAudioDevices`) stops both streams, so the next start
/// follows a new default device. `macVoiceModule` = "webrtc" in the defaults (or
/// `-macVoiceModule webrtc`) keeps WebRTC's own module instead.
enum MacVoiceIOPlan {
    enum Mode: String, Equatable, Sendable {
        case none, outputOnly, plainInput, voiceProcessing
        var records: Bool { self == .plainInput || self == .voiceProcessing }
    }

    /// What the device runs for what WebRTC asked (`output` / `input`: playout / recording
    /// initialized) and what the Mac allows.
    static func mode(output: Bool, input: Bool, micAllowed: Bool, hasInput: Bool,
                     voiceProcessingFailed: Bool, inputFailed: Bool) -> Mode {
        if input && micAllowed && hasInput && !inputFailed {
            return voiceProcessingFailed ? .plainInput : .voiceProcessing
        }
        return output || input ? .outputOnly : .none
    }

    /// The next mode to try when `mode` failed to start.
    static func fallback(_ mode: Mode) -> Mode {
        switch mode {
        case .voiceProcessing: return .plainInput
        case .plainInput: return .outputOnly
        case .outputOnly, .none: return .none
        }
    }

    /// The app's manager plays and records through `MacVoiceDevice` unless the defaults say
    /// "webrtc" (WebRTC's own macOS module, as before 2026-12-07).
    static func usesDevice(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: "macVoiceModule") != "webrtc"
    }

    /// The system's default input device exists (no CoreAudio isolation needed: a read).
    static func hasDefaultInput() -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown
    }
}

/// 16-bit PCM (WebRTC's) to and from the engine's floats.
enum MacPCM {
    static func toInt16(_ src: UnsafePointer<Float>, stride: Int, _ dst: UnsafeMutablePointer<Int16>, _ count: Int) {
        for i in 0..<count {
            let v = max(-1, min(1, src[i * stride]))
            dst[i] = Int16(v * 32767)
        }
    }

    static func toFloat(_ src: UnsafePointer<Int16>, _ dst: UnsafeMutablePointer<Float>, _ count: Int) {
        for i in 0..<count { dst[i] = Float(src[i]) / 32768 }
    }
}

/// The audio the device runs (`EngineVoiceIO`; MacVoiceDeviceTests: a fake). Its callbacks run
/// on the audio threads with mono 16-bit buffers of `frames` samples.
protocol MacVoiceIO: AnyObject {
    typealias Render = (_ stamp: UnsafePointer<AudioTimeStamp>, _ frames: UInt32, _ out: UnsafeMutablePointer<Int16>) -> Void
    typealias Deliver = (_ stamp: UnsafePointer<AudioTimeStamp>, _ frames: UInt32, _ samples: UnsafeMutablePointer<Int16>) -> Void
    /// Starts in `mode` (never `.none`); the input's sample rate, nil without input. Throws when
    /// it cannot (the device then tries `MacVoiceIOPlan.fallback`). `changed`: the engine's
    /// configuration changed under it (it stopped), from any thread.
    func start(_ mode: MacVoiceIOPlan.Mode, render: @escaping Render, deliver: @escaping Deliver,
               changed: @escaping @Sendable () -> Void) throws -> Double?
    func stop()
}

/// The `RTCAudioDevice` of the app's manager on macOS (see `MacVoiceIOPlan`). WebRTC calls the
/// protocol from its audio module's thread; `microphoneAllowed()` and an engine change hop
/// onto it (`dispatchAsync`), so the engine is only ever changed there.
final class MacVoiceDevice: NSObject, RTCAudioDevice, @unchecked Sendable {
    static let shared = MacVoiceDevice()

    static let outputRate: Double = 48_000
    static let ioDuration: TimeInterval = 0.01

    /// Read by the audio threads without a lock.
    private final class Flags: Sendable {
        let playing = Atomic<Bool>(false)
        let recording = Atomic<Bool>(false)
    }

    private let lock = NSLock()
    private let flags = Flags()
    private let makeIO: () -> MacVoiceIO
    private let micAllowed: @Sendable () -> Bool
    private let hasInput: @Sendable () -> Bool
    private let report: @Sendable (String) -> Void

    private var delegate: RTCAudioDeviceDelegate?
    private var io: MacVoiceIO?
    private var initialized = false
    private var playoutReady = false, recordingReady = false
    private var playing = false, recording = false
    private var current: MacVoiceIOPlan.Mode = .none
    private var inputRate: Double = MacVoiceDevice.outputRate
    private var voiceProcessingFailed = false, inputFailed = false
    private var builds = 0

    /// `makeIO`: the engine (tests: a fake). `micAllowed` / `hasInput`: the Mac's answers.
    init(makeIO: @escaping () -> MacVoiceIO = { EngineVoiceIO() },
         micAllowed: @escaping @Sendable () -> Bool = { AVAudioApplication.shared.recordPermission == .granted },
         hasInput: @escaping @Sendable () -> Bool = { MacVoiceIOPlan.hasDefaultInput() },
         report: @escaping @Sendable (String) -> Void = { message in
             DispatchQueue.main.async { MainActor.assumeIsolated { _ = ErrorReporter.shared.report(kind: "macVoiceIO", message: message) } }
         }) {
        self.makeIO = makeIO
        self.micAllowed = micAllowed
        self.hasInput = hasInput
        self.report = report
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    // MARK: - What the tests read

    /// The mode the engine runs (`.none`: stopped).
    var mode: MacVoiceIOPlan.Mode { locked { current } }
    /// How many engines were started (a mode change, a rebind, a fallback).
    var engineStarts: Int { locked { builds } }

    // MARK: - RTCAudioDevice

    var deviceInputSampleRate: Double { locked { inputRate } }
    var inputIOBufferDuration: TimeInterval { Self.ioDuration }
    var inputNumberOfChannels: Int { 1 }
    var inputLatency: TimeInterval { 0 }
    var deviceOutputSampleRate: Double { Self.outputRate }
    var outputIOBufferDuration: TimeInterval { Self.ioDuration }
    var outputNumberOfChannels: Int { 1 }
    var outputLatency: TimeInterval { 0 }

    var isInitialized: Bool { locked { initialized } }

    func initialize(with delegate: RTCAudioDeviceDelegate) -> Bool {
        locked {
            self.delegate = delegate
            initialized = true
        }
        return true
    }

    func terminateDevice() -> Bool {
        locked {
            playoutReady = false; playing = false
            recordingReady = false; recording = false
        }
        flags.playing.store(false, ordering: .relaxed)
        flags.recording.store(false, ordering: .relaxed)
        refresh(running: false)
        locked {
            delegate = nil
            initialized = false
        }
        return true
    }

    var isPlayoutInitialized: Bool { locked { playoutReady } }
    func initializePlayout() -> Bool {
        locked { playoutReady = true }
        refresh(running: false)
        return true
    }

    var isPlaying: Bool { locked { playing } }
    func startPlayout() -> Bool {
        locked { playoutReady = true; playing = true }
        refresh(running: false)
        flags.playing.store(true, ordering: .relaxed)
        return true
    }

    /// Stopped playout is uninitialized (AudioDeviceMac's rule): the next start opens the
    /// default device of that moment.
    func stopPlayout() -> Bool {
        flags.playing.store(false, ordering: .relaxed)
        locked { playing = false; playoutReady = false }
        refresh(running: false)
        return true
    }

    var isRecordingInitialized: Bool { locked { recordingReady } }
    func initializeRecording() -> Bool {
        locked { recordingReady = true }
        refresh(running: false)
        return true
    }

    var isRecording: Bool { locked { recording } }
    func startRecording() -> Bool {
        locked { recordingReady = true; recording = true }
        refresh(running: false)
        flags.recording.store(true, ordering: .relaxed)
        return true
    }

    func stopRecording() -> Bool {
        flags.recording.store(false, ordering: .relaxed)
        locked { recording = false; recordingReady = false }
        refresh(running: false)
        return true
    }

    // MARK: - From outside the audio module

    /// The first unmute was allowed: a call that records gets its microphone now.
    func microphoneAllowed() {
        hop { $0.refresh(running: true) }
    }

    /// The engine stopped under us (its devices or their format changed): start it again.
    private func engineChanged() {
        hop { device in
            device.locked { device.current = .none }  // whatever it was, it no longer runs
            device.refresh(running: true)
        }
    }

    private func hop(_ work: @escaping @Sendable (MacVoiceDevice) -> Void) {
        guard let delegate = locked({ delegate }) else { return }
        delegate.dispatchAsync { [weak self] in
            guard let self else { return }
            work(self)
        }
    }

    /// Posted (any thread) whenever the engine's mode is set; `object` is the `MacVoiceIOPlan.Mode`.
    /// `MacSoundDuck` reads it: in `voiceProcessing` the table sounds are in Apple's reference.
    static let modeChanged = Notification.Name("MacVoiceDevice.modeChanged")

    private static func announce(_ mode: MacVoiceIOPlan.Mode) {
        NotificationCenter.default.post(name: modeChanged, object: mode)
    }

    // MARK: - The engine

    /// Starts, changes or stops the engine for what is asked now. `running`: called while the
    /// audio module may be streaming (an unmute, an engine change), so it is told its threads
    /// and input parameters may change.
    private func refresh(running: Bool) {
        let (want, delegate, io) = locked { () -> (MacVoiceIOPlan.Mode, RTCAudioDeviceDelegate?, MacVoiceIO?) in
            let want = MacVoiceIOPlan.mode(output: playoutReady, input: recordingReady, micAllowed: micAllowed(),
                                           hasInput: recordingReady && hasInput(),
                                           voiceProcessingFailed: voiceProcessingFailed, inputFailed: inputFailed)
            return (want, self.delegate, self.io)
        }
        guard want != locked({ current }) || (want != .none && io == nil) else { return }
        io?.stop()
        guard want != .none, let delegate else {
            locked { self.io = nil; current = .none }
            if want == .none { print("[Voice] Mac audio stopped") }
            Self.announce(.none)
            return
        }
        let engine = io ?? makeIO()
        let oldRate = locked { inputRate }
        var mode = want
        var rate: Double?
        while mode != .none {
            do {
                rate = try engine.start(mode, render: renderer(delegate), deliver: deliverer(delegate),
                                        changed: { [weak self] in self?.engineChanged() })
                break
            } catch {
                let next = MacVoiceIOPlan.fallback(mode)
                let message = "Mac audio: \(mode.rawValue) did not start (\(error.localizedDescription)); trying \(next.rawValue)"
                print("[Voice] \(message)")
                report(message)
                locked {
                    if mode == .voiceProcessing { voiceProcessingFailed = true }
                    if mode == .plainInput { inputFailed = true }
                }
                mode = next
            }
        }
        locked {
            self.io = mode == .none ? nil : engine
            current = mode
            builds += mode == .none ? 0 : 1
            if let rate { inputRate = rate }
        }
        print("[Voice] Mac audio: \(mode.rawValue)\(rate.map { " (input \(Int($0)) Hz)" } ?? "")")
        Self.announce(mode)
        if running {
            delegate.dispatchSync {
                delegate.notifyAudioOutputInterrupted()
                delegate.notifyAudioInputInterrupted()
                if let rate, rate != oldRate { delegate.notifyAudioInputParametersChange() }
            }
        }
    }

    /// WebRTC's playout into the engine's buffer (silence while not playing).
    private func renderer(_ delegate: RTCAudioDeviceDelegate) -> MacVoiceIO.Render {
        let get = delegate.getPlayoutData
        let flags = self.flags
        return { stamp, frames, out in
            guard flags.playing.load(ordering: .relaxed) else {
                out.update(repeating: 0, count: Int(frames))
                return
            }
            var list = AudioBufferList(mNumberBuffers: 1,
                                       mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: frames * 2, mData: out))
            var actionFlags = AudioUnitRenderActionFlags()
            if get(&actionFlags, stamp, 0, frames, &list) != noErr {
                out.update(repeating: 0, count: Int(frames))
            }
        }
    }

    /// The engine's microphone into WebRTC (nothing while not recording).
    private func deliverer(_ delegate: RTCAudioDeviceDelegate) -> MacVoiceIO.Deliver {
        let deliver = delegate.deliverRecordedData
        let flags = self.flags
        return { stamp, frames, samples in
            guard flags.recording.load(ordering: .relaxed) else { return }
            var list = AudioBufferList(mNumberBuffers: 1,
                                       mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: frames * 2, mData: samples))
            var actionFlags = AudioUnitRenderActionFlags()
            _ = deliver(&actionFlags, stamp, 1, frames, &list, nil, nil)
        }
    }
}

/// One AVAudioEngine: WebRTC's playout through a source node into the main mixer, and in the
/// recording modes the input node into a sink node, with voice processing on the input node in
/// `.voiceProcessing` (which puts the output on Apple's voice processing too: the reference).
/// Apple's gain control is off (WebRTC's runs, as before), and the other audio (the table
/// sounds, other apps) is ducked as little as macOS allows.
final class EngineVoiceIO: MacVoiceIO {
    static let maxFrames = 8192
    struct NoInput: LocalizedError { var errorDescription: String? { "no input format" } }

    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    /// Tests: nothing reaches the speakers (the VM's sound device is the host's), and each
    /// buffer played / recorded is shown to `meter` (true: played) on the audio thread.
    private let muted: Bool
    private let meter: (@Sendable (Bool, UnsafePointer<Int16>, Int) -> Void)?
    /// The table sounds and the bid tune, added to WebRTC's playout so they are in voice
    /// processing's reference (cancelled from the microphone) instead of other audio beside it.
    private let mix: TableSoundMix?

    init(muted: Bool = false, mix: TableSoundMix? = .shared,
         meter: (@Sendable (Bool, UnsafePointer<Int16>, Int) -> Void)? = nil) {
        self.muted = muted
        self.mix = mix
        self.meter = meter
    }
    private let playBuffer = UnsafeMutablePointer<Int16>.allocate(capacity: EngineVoiceIO.maxFrames)
    private let recordBuffer = UnsafeMutablePointer<Int16>.allocate(capacity: EngineVoiceIO.maxFrames)

    deinit {
        stop()
        playBuffer.deallocate()
        recordBuffer.deallocate()
    }

    func start(_ mode: MacVoiceIOPlan.Mode, render: @escaping Render, deliver: @escaping Deliver,
               changed: @escaping @Sendable () -> Void) throws -> Double? {
        stop()
        let engine = AVAudioEngine()
        if mode == .voiceProcessing {
            try engine.inputNode.setVoiceProcessingEnabled(true)
            engine.inputNode.isVoiceProcessingAGCEnabled = false
            engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration =
                AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
        }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: MacVoiceDevice.outputRate, channels: 1) else { throw NoInput() }
        let playBuffer = self.playBuffer
        let meter = self.meter
        let mix = self.mix
        mix?.prepare()
        let source = AVAudioSourceNode(format: format) { isSilence, stamp, frames, data in
            let list = UnsafeMutableAudioBufferListPointer(data)
            let n = Int(frames)
            guard n <= EngineVoiceIO.maxFrames, let out = list.first?.mData?.assumingMemoryBound(to: Float.self) else {
                for buffer in list { if let d = buffer.mData { memset(d, 0, Int(buffer.mDataByteSize)) } }
                isSilence.pointee = true
                return noErr
            }
            render(stamp, frames, playBuffer)
            meter?(true, playBuffer, n)
            MacPCM.toFloat(playBuffer, out, n)
            mix?.mix(into: out, frames: n, rate: MacVoiceDevice.outputRate)
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        if let link = Self.outputLink(mode, input: engine.inputNode.outputFormat(forBus: 0),
                                      output: engine.outputNode.outputFormat(forBus: 0)) {
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: link)
        }
        if muted { engine.mainMixerNode.outputVolume = 0 }
        var rate: Double?
        if mode.records {
            let input = engine.inputNode.outputFormat(forBus: 0)
            guard input.sampleRate > 0, input.channelCount > 0 else { throw NoInput() }
            let recordBuffer = self.recordBuffer
            let sink = AVAudioSinkNode { stamp, frames, data in
                let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: data))
                let n = Int(frames)
                guard n <= EngineVoiceIO.maxFrames, let first = list.first,
                      let src = first.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
                // channel 0: a deinterleaved buffer per channel, or interleaved in one
                MacPCM.toInt16(src, stride: max(1, Int(first.mNumberChannels)), recordBuffer, n)
                meter?(false, recordBuffer, n)
                deliver(stamp, frames, recordBuffer)
                return noErr
            }
            engine.attach(sink)
            engine.connect(engine.inputNode, to: sink, format: input)
            rate = input.sampleRate
        }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                                          queue: nil) { _ in changed() }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            stop()
            throw error
        }
        self.engine = engine
        return rate
    }

    /// The main mixer's link to the output under voice processing: at the microphone's rate.
    /// The unit refuses to initialize when its client input and output formats differ in rate
    /// (-10875, "client-side input and output formats do not match"): on a MacBook Pro the main
    /// mixer ran at 44.1 kHz while the processed microphone was 48 kHz, so every call fell back
    /// to the plain input (seen out loud on the owner's MacBook, 2026-12-07; the tart VM's sound
    /// device had them equal). nil: leave AVAudioEngine's own link (no voice processing, or no
    /// usable format).
    static func outputLink(_ mode: MacVoiceIOPlan.Mode, input: AVAudioFormat, output: AVAudioFormat) -> AVAudioFormat? {
        guard mode == .voiceProcessing, input.sampleRate > 0 else { return nil }
        // more than 2 channels needs the device's layout (a plain channel count is nil there)
        if output.channelCount > 2, let layout = output.channelLayout {
            return AVAudioFormat(standardFormatWithSampleRate: input.sampleRate, channelLayout: layout)
        }
        return AVAudioFormat(standardFormatWithSampleRate: input.sampleRate, channels: min(2, max(1, output.channelCount)))
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.stop()
        engine = nil
    }
}
#endif
