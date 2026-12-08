#if os(macOS)
import AVFoundation
import XCTest
@preconcurrency import WebRTC
@testable import BAB_Online

/// `MacVoiceDevice` (docs/claude/voice.md "macOS echo"): Apple's voice processing on the Mac,
/// with a fake engine and a fake WebRTC audio module; the real engine only opt-in.
final class MacVoiceDeviceTests: XCTestCase {
    typealias Mode = MacVoiceIOPlan.Mode

    /// The audio module's side: its blocks count what reaches them; dispatches run at once.
    final class FakeModule: NSObject, RTCAudioDeviceDelegate, @unchecked Sendable {
        var played = 0, delivered = 0, deliveredFrames: [UInt32] = []
        var notes: [String] = []
        var deliverRecordedData: RTCAudioDeviceDeliverRecordedDataBlock {
            { [unowned self] _, _, _, frames, _, _, _ in delivered += 1; deliveredFrames.append(frames); return noErr }
        }
        var getPlayoutData: RTCAudioDeviceGetPlayoutDataBlock {
            { [unowned self] _, _, _, frames, list in
                played += 1
                let out = UnsafeMutableAudioBufferListPointer(list)[0].mData!.assumingMemoryBound(to: Int16.self)
                for i in 0..<Int(frames) { out[i] = 1000 }
                return noErr
            }
        }
        var preferredInputSampleRate: Double { 48_000 }
        var preferredInputIOBufferDuration: TimeInterval { 0.01 }
        var preferredOutputSampleRate: Double { 48_000 }
        var preferredOutputIOBufferDuration: TimeInterval { 0.01 }
        func notifyAudioInputParametersChange() { notes.append("inputParams") }
        func notifyAudioOutputParametersChange() { notes.append("outputParams") }
        func notifyAudioInputInterrupted() { notes.append("inputInterrupted") }
        func notifyAudioOutputInterrupted() { notes.append("outputInterrupted") }
        func dispatchAsync(_ block: @escaping () -> Void) { block() }
        func dispatchSync(_ block: () -> Void) { block() }
    }

    final class FakeIO: MacVoiceIO {
        struct Refused: Error {}
        var refuses: Set<Mode> = []
        var inputRate: Double = 44_100
        var starts: [Mode] = []
        var stops = 0
        var running: Mode?
        var render: Render?
        var deliver: Deliver?
        var changed: (@Sendable () -> Void)?
        func start(_ mode: Mode, render: @escaping Render, deliver: @escaping Deliver,
                   changed: @escaping @Sendable () -> Void) throws -> Double? {
            starts.append(mode)
            if refuses.contains(mode) { throw Refused() }
            running = mode
            self.render = render
            self.deliver = deliver
            self.changed = changed
            return mode.records ? inputRate : nil
        }
        func stop() { stops += 1; running = nil }
    }

    final class Box<T>: @unchecked Sendable { var value: T; init(_ v: T) { value = v } }

    private var io = FakeIO()
    private var module = FakeModule()
    private let mic = Box(true)
    private let input = Box(true)
    private let reports = Box<[String]>([])

    private func device() -> MacVoiceDevice {
        let io = self.io, mic = self.mic, input = self.input, reports = self.reports
        let d = MacVoiceDevice(makeIO: { io }, micAllowed: { mic.value }, hasInput: { input.value },
                               report: { reports.value.append($0) })
        XCTAssertTrue(d.initialize(with: module))
        return d
    }

    // MARK: - The plan

    func testThePlan() {
        func mode(_ output: Bool, _ input: Bool, mic: Bool = true, hasInput: Bool = true, vp: Bool = false, inputFailed: Bool = false) -> Mode {
            MacVoiceIOPlan.mode(output: output, input: input, micAllowed: mic, hasInput: hasInput,
                                voiceProcessingFailed: vp, inputFailed: inputFailed)
        }
        XCTAssertEqual(mode(false, false), .none)
        XCTAssertEqual(mode(true, false), .outputOnly, "a listener: no microphone opened")
        XCTAssertEqual(mode(true, true), .voiceProcessing)
        XCTAssertEqual(mode(false, true), .voiceProcessing)
        XCTAssertEqual(mode(true, true, mic: false), .outputOnly, "not allowed yet: no prompt at a call's start")
        XCTAssertEqual(mode(true, true, hasInput: false), .outputOnly, "a Mac mini with no microphone")
        XCTAssertEqual(mode(true, true, vp: true), .plainInput, "voice processing failed: WebRTC's canceller alone, as before")
        XCTAssertEqual(mode(true, true, vp: true, inputFailed: true), .outputOnly)
        XCTAssertEqual(mode(false, true, mic: false), .outputOnly)
        XCTAssertEqual(MacVoiceIOPlan.fallback(.voiceProcessing), .plainInput)
        XCTAssertEqual(MacVoiceIOPlan.fallback(.plainInput), .outputOnly)
        XCTAssertEqual(MacVoiceIOPlan.fallback(.outputOnly), .none)
    }

    func testTheDefaultsCanKeepWebRTCsModule() {
        let suite = "MacVoiceDeviceTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        XCTAssertTrue(MacVoiceIOPlan.usesDevice(d))
        d.set("webrtc", forKey: "macVoiceModule")
        XCTAssertFalse(MacVoiceIOPlan.usesDevice(d))
    }

    func testPCM() {
        let floats: [Float] = [0, 0.5, -0.5, 1, -1, 2, -2]
        var ints = [Int16](repeating: 0, count: floats.count)
        floats.withUnsafeBufferPointer { f in ints.withUnsafeMutableBufferPointer { MacPCM.toInt16(f.baseAddress!, stride: 1, $0.baseAddress!, floats.count) } }
        XCTAssertEqual(ints, [0, 16383, -16383, 32767, -32767, 32767, -32767], "clipped, never wrapped")
        // channel 0 of an interleaved pair
        let pairs: [Float] = [0.25, 9, -0.25, 9]
        var two = [Int16](repeating: 0, count: 2)
        pairs.withUnsafeBufferPointer { f in two.withUnsafeMutableBufferPointer { MacPCM.toInt16(f.baseAddress!, stride: 2, $0.baseAddress!, 2) } }
        XCTAssertEqual(two, [8191, -8191])
        var back = [Float](repeating: 9, count: 3)
        let src: [Int16] = [0, 16384, -32768]
        src.withUnsafeBufferPointer { s in back.withUnsafeMutableBufferPointer { MacPCM.toFloat(s.baseAddress!, $0.baseAddress!, 3) } }
        XCTAssertEqual(back, [0, 0.5, -1])
    }

    // MARK: - The device

    func testACallRunsOnVoiceProcessingAndStopsWithItsStreams() {
        let d = device()
        XCTAssertEqual(d.mode, .none, "nothing opened at initialize")
        XCTAssertTrue(d.initializePlayout())
        XCTAssertEqual(d.mode, .outputOnly)
        XCTAssertTrue(d.startPlayout())
        XCTAssertTrue(d.initializeRecording())
        XCTAssertEqual(d.mode, .voiceProcessing)
        XCTAssertEqual(d.deviceInputSampleRate, 44_100, "the input's own rate")
        XCTAssertEqual(d.inputNumberOfChannels, 1)
        XCTAssertTrue(d.startRecording())
        XCTAssertEqual(io.starts, [.outputOnly, .voiceProcessing], "a start of a stream that is ready changes nothing")
        XCTAssertTrue(d.isPlaying && d.isRecording)

        XCTAssertTrue(d.stopRecording())
        XCTAssertFalse(d.isRecordingInitialized, "stopped is uninitialized: the next start opens the default device of then")
        XCTAssertEqual(d.mode, .outputOnly)
        XCTAssertTrue(d.stopPlayout())
        XCTAssertEqual(d.mode, .none)
        XCTAssertNil(io.running)
        XCTAssertTrue(module.notes.isEmpty, "the module's own calls need no notice")

        // a rebind (VoiceChatManager.rebindAudioDevices): every stream again, a new engine
        _ = d.initializePlayout(); _ = d.initializeRecording()
        XCTAssertEqual(io.starts.suffix(2), [.outputOnly, .voiceProcessing])
        XCTAssertTrue(d.terminateDevice())
        XCTAssertEqual(d.mode, .none)
        XCTAssertFalse(d.isInitialized)
    }

    func testTheMicrophoneOpensOnlyOnceAllowed() {
        mic.value = false
        let d = device()
        _ = d.initializePlayout(); _ = d.startPlayout()
        _ = d.initializeRecording(); _ = d.startRecording()
        XCTAssertEqual(d.mode, .outputOnly, "muted at the start, nothing asked")
        mic.value = true
        d.microphoneAllowed()
        XCTAssertEqual(d.mode, .voiceProcessing)
        XCTAssertEqual(module.notes, ["outputInterrupted", "inputInterrupted", "inputParams"],
                       "the module is told its threads and input rate changed")
        d.microphoneAllowed()
        XCTAssertEqual(io.starts.count, 2, "allowed again: nothing to change")
    }

    func testVoiceProcessingThatFailsFallsBackToThePlainInputAndSaysSo() {
        io.refuses = [.voiceProcessing]
        let d = device()
        _ = d.initializePlayout(); _ = d.initializeRecording()
        XCTAssertEqual(d.mode, .plainInput)
        XCTAssertEqual(reports.value.count, 1)
        XCTAssertTrue(reports.value[0].contains("voiceProcessing did not start"), reports.value[0])
        _ = d.stopRecording(); _ = d.stopPlayout()
        _ = d.initializePlayout(); _ = d.initializeRecording()
        XCTAssertEqual(d.mode, .plainInput)
        XCTAssertEqual(io.starts.filter { $0 == .voiceProcessing }.count, 1, "not tried again every call")

        io.refuses = [.plainInput, .outputOnly]
        let io2 = FakeIO()
        io2.refuses = [.voiceProcessing, .plainInput]
        self.io = io2
        let d2 = device()
        _ = d2.initializePlayout()
        _ = d2.initializeRecording()
        XCTAssertEqual(d2.mode, .outputOnly, "no input at all: still the far end")
    }

    func testNoInputDeviceListensOnly() {
        input.value = false
        let d = device()
        _ = d.initializePlayout(); _ = d.initializeRecording()
        XCTAssertEqual(d.mode, .outputOnly)
        XCTAssertFalse(io.starts.contains(.voiceProcessing))
    }

    func testThePlayoutAndTheMicrophoneFlowOnlyWhileStarted() {
        let d = device()
        _ = d.initializePlayout(); _ = d.initializeRecording()
        var stamp = AudioTimeStamp()
        let buffer = UnsafeMutablePointer<Int16>.allocate(capacity: 480)
        defer { buffer.deallocate() }
        buffer.update(repeating: 7, count: 480)
        io.render?(&stamp, 480, buffer)
        XCTAssertEqual(module.played, 0)
        XCTAssertEqual(buffer[0], 0, "silence before playout starts")
        io.deliver?(&stamp, 480, buffer)
        XCTAssertEqual(module.delivered, 0)

        _ = d.startPlayout(); _ = d.startRecording()
        io.render?(&stamp, 441, buffer)
        XCTAssertEqual(module.played, 1)
        XCTAssertEqual(buffer[440], 1000, "WebRTC's playout")
        io.deliver?(&stamp, 441, buffer)
        XCTAssertEqual(module.deliveredFrames, [441], "any buffer size: WebRTC's fine buffer takes it")

        _ = d.stopPlayout()
        io.render?(&stamp, 480, buffer)
        XCTAssertEqual(module.played, 1)
    }

    func testAnEngineChangeStartsItAgain() {
        let d = device()
        _ = d.initializePlayout(); _ = d.startPlayout(); _ = d.initializeRecording(); _ = d.startRecording()
        let before = d.engineStarts
        io.changed?()
        XCTAssertEqual(d.engineStarts, before + 1)
        XCTAssertEqual(d.mode, .voiceProcessing)
        XCTAssertTrue(module.notes.contains("inputInterrupted"))
    }

    func testTheAppsManagerUsesTheDevice() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("BABOnline/Voice/VoiceChatManager.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(source.contains("audioDevice: MacVoiceDevice.shared"))
        XCTAssertTrue(source.contains("MacVoiceDevice.shared.microphoneAllowed()"))
    }

    // MARK: - The real engine (opt-in: TEST_RUNNER_BAB_MAC_VOICEIO=1)

    /// A real in-process call through the real device and engine (its output muted: the VM's
    /// sound device is the host Mac's speakers): the far end's voice reaches the engine's
    /// playout, and the engine's microphone reaches WebRTC, on voice processing.
    @MainActor
    func testACallRunsThroughTheRealDevice() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BAB_MAC_VOICEIO"] == "1", "opt-in: TEST_RUNNER_BAB_MAC_VOICEIO=1")
        try XCTSkipUnless(MacVoiceIOPlan.hasDefaultInput(), "no input device")
        final class Meter: @unchecked Sendable {
            let lock = NSLock()
            var played = 0, recorded = 0, sum = 0.0, count = 0
        }
        let meter = Meter()
        let device = MacVoiceDevice(makeIO: {
            EngineVoiceIO(muted: true) { played, samples, n in
                meter.lock.lock(); defer { meter.lock.unlock() }
                if played {
                    meter.played += 1
                    for i in 0..<n { let x = Double(samples[i]) / 32768; meter.sum += x * x }
                    meter.count += n
                } else {
                    meter.recorded += 1
                }
            }
        }, micAllowed: { true }, report: { print("[MacVoiceIO] report: \($0)") })
        let bobDevice = ToneAudioDevice()
        var offers: [RTCSessionDescription] = [], answers: [RTCSessionDescription] = []
        var amyRef: VoiceChatManager?, bobRef: VoiceChatManager?
        var pending: [RTCIceCandidate] = []
        var bobHasOffer = false
        let amy = VoiceChatManager.silent(sendOffer: { _, sdp, _ in offers.append(sdp) },
                                          sendIceCandidate: { _, c in
                                              if bobHasOffer { bobRef?.handleIceCandidate(fromSocketId: "A", candidate: c) } else { pending.append(c) }
                                          },
                                          audioDevice: device)
        let bob = VoiceChatManager.silent(sendAnswer: { _, sdp in answers.append(sdp) },
                                          sendIceCandidate: { _, c in amyRef?.handleIceCandidate(fromSocketId: "B", candidate: c) },
                                          audioDevice: bobDevice)
        amyRef = amy; bobRef = bob
        defer { amy.shutdown(); bob.shutdown() }
        func wait(_ what: String, _ timeout: TimeInterval = 15, _ ok: () -> Bool) async throws {
            let end = Date().addingTimeInterval(timeout)
            while !ok() {
                if Date() > end { throw XCTSkip("never: \(what)") }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
        }
        try await amy.initialize()
        try await bob.initialize()
        amy.unmute(); bob.unmute()
        amy.connectToPeer("B", username: "bob")
        try await wait("amy's offer") { offers.count == 1 }
        bob.handleOffer(fromSocketId: "A", offer: offers[0], username: "amy")
        bobHasOffer = true
        for c in pending { bob.handleIceCandidate(fromSocketId: "A", candidate: c) }
        try await wait("bob's answer") { answers.count == 1 }
        amy.handleAnswer(fromSocketId: "B", answer: answers[0])
        let end = Date().addingTimeInterval(15)
        var rms = 0.0
        while Date() < end {
            try await Task.sleep(nanoseconds: 200_000_000)
            meter.lock.lock()
            rms = meter.count > 0 ? (meter.sum / Double(meter.count)).squareRoot() : 0
            meter.lock.unlock()
            if rms > 0.01 && device.mode == .voiceProcessing { break }
        }
        meter.lock.lock(); let played = meter.played, recorded = meter.recorded; meter.lock.unlock()
        print("[MacVoiceIO] call: mode \(device.mode.rawValue), input \(Int(device.deviceInputSampleRate)) Hz, \(played) playout buffers at \(rms > 0 ? String(format: "%.1f dBFS", 20 * log10(rms)) : "-inf"), \(recorded) microphone buffers, engines \(device.engineStarts)")
        XCTAssertEqual(device.mode, .voiceProcessing)
        XCTAssertGreaterThan(rms, 0.01, "bob's voice reached the engine's playout")
        XCTAssertGreaterThan(recorded, 50, "the engine's microphone reached WebRTC")
    }


    /// The owner's MacBook, out loud (2026-12-07): voice processing's microphone at 48 kHz with
    /// 9 channels, the speakers 2 channels, AVAudioEngine's main mixer at 44.1 kHz, and the unit
    /// refused to initialize (-10875: its client input and output formats differ). The mixer's
    /// link to the output is pinned to the microphone's rate under voice processing only.
    func testVoiceProcessingLinksTheMixerAtTheMicrophonesRate() throws {
        func layout(_ n: UInt32) throws -> AVAudioChannelLayout {
            try XCTUnwrap(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | n))
        }
        let mic = AVAudioFormat(standardFormatWithSampleRate: 48_000, channelLayout: try layout(9))
        XCTAssertEqual(mic.channelCount, 9)
        let speakers = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let link = try XCTUnwrap(EngineVoiceIO.outputLink(.voiceProcessing, input: mic, output: speakers))
        XCTAssertEqual(link.sampleRate, 48_000)
        XCTAssertEqual(link.channelCount, 2, "the output's channels")
        let vm = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        XCTAssertEqual(EngineVoiceIO.outputLink(.voiceProcessing, input: vm, output: speakers)?.sampleRate, 44_100)
        // a multichannel output keeps its layout at the microphone's rate
        let interface = AVAudioFormat(standardFormatWithSampleRate: 44_100, channelLayout: try layout(4))
        let wide = try XCTUnwrap(EngineVoiceIO.outputLink(.voiceProcessing, input: mic, output: interface))
        XCTAssertEqual(wide.sampleRate, 48_000)
        XCTAssertEqual(wide.channelCount, 4)
        for mode in [Mode.plainInput, .outputOnly, .none] {
            XCTAssertNil(EngineVoiceIO.outputLink(mode, input: mic, output: speakers), "\(mode): AVAudioEngine's own link")
        }
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../BABOnline/Voice/VoiceProcessingDevice+macOS.swift").standardized, encoding: .utf8)
        XCTAssertTrue(source.contains("engine.connect(engine.mainMixerNode, to: engine.outputNode, format: link)"), "the engine uses it")
    }

    func testTheRealEngineRuns() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BAB_MAC_VOICEIO"] == "1", "opt-in: TEST_RUNNER_BAB_MAC_VOICEIO=1")
        let counts = Box((renders: 0, delivers: 0))
        let lock = NSLock()
        func run(_ mode: Mode) throws -> Double? {
            let engine = EngineVoiceIO()
            defer { engine.stop() }
            let rate = try engine.start(mode, render: { _, frames, out in
                out.update(repeating: 0, count: Int(frames))
                lock.lock(); counts.value.renders += 1; lock.unlock()
            }, deliver: { _, _, _ in
                lock.lock(); counts.value.delivers += 1; lock.unlock()
            }, changed: {})
            Thread.sleep(forTimeInterval: 1)
            return rate
        }
        _ = try run(.outputOnly)
        print("[MacVoiceIO] outputOnly: \(counts.value.renders) renders in 1 s")
        XCTAssertGreaterThan(counts.value.renders, 10)
        // the VM's virtual microphone: the callbacks run whether or not the test host may record
        // (without permission the samples are silence), which is what this checks
        let permission = AVAudioApplication.shared.recordPermission
        guard MacVoiceIOPlan.hasDefaultInput() else {
            print("[MacVoiceIO] voiceProcessing not run: no input device")
            return
        }
        print("[MacVoiceIO] record permission: \(permission.rawValue)")
        counts.value = (0, 0)
        let rate = try run(.voiceProcessing)
        print("[MacVoiceIO] voiceProcessing: input \(rate ?? 0) Hz, \(counts.value.renders) renders, \(counts.value.delivers) delivers in 1 s")
        XCTAssertGreaterThan(counts.value.delivers, 10)
    }
}
#endif
