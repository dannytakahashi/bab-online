#if os(iOS)
import AVFoundation
import XCTest
@preconcurrency import WebRTC
@testable import BAB_Online

/// `VoiceMixHook`: the table sounds inside WebRTC's VoiceProcessingIO output on iOS.
final class VoiceMixHookTests: XCTestCase {
    func testTheWebRTCImageImportsAudioUnitSetProperty() {
        // the symbol the hook rebinds (before or after install, it is there)
        XCTAssertFalse(VoiceDucking.slots(in: VoiceDucking.imageSuffix, "_AudioUnitSetProperty").isEmpty)
    }

    func testFormats() throws {
        var int16 = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
                                                mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                                                mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1,
                                                mBitsPerChannel: 16, mReserved: 0)
        let f = try XCTUnwrap(VoiceMixHook.format(of: int16))
        XCTAssertTrue(f.int16)
        XCTAssertFalse(f.float)
        XCTAssertTrue(f.interleaved)
        XCTAssertEqual(f.rate, 48_000)
        var float = int16
        float.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved
        float.mBitsPerChannel = 32
        let g = try XCTUnwrap(VoiceMixHook.format(of: float))
        XCTAssertTrue(g.float)
        XCTAssertFalse(g.interleaved)
        int16.mBitsPerChannel = 24
        XCTAssertNil(VoiceMixHook.format(of: int16), "a format the mix cannot add to: left alone")
        var aac = float
        aac.mFormatID = kAudioFormatMPEG4AAC
        XCTAssertNil(VoiceMixHook.format(of: aac))
    }

    /// A unit that is not VoiceProcessingIO goes to AudioToolbox untouched.
    func testOtherUnitsAreLeftAlone() throws {
        var desc = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_RemoteIO,
                                             componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        let component = try XCTUnwrap(AudioComponentFindNext(nil, &desc))
        var unit: AudioUnit?
        XCTAssertEqual(AudioComponentInstanceNew(component, &unit), noErr)
        let u = try XCTUnwrap(unit)
        defer { AudioComponentInstanceDispose(u) }
        let before = VoiceMixHook.wrappedCallbacks
        var cb = AURenderCallbackStruct(inputProc: { _, _, _, _, _, _ in noErr }, inputProcRefCon: UnsafeMutableRawPointer(bitPattern: 1))
        XCTAssertEqual(VoiceMixHook.setProperty(u, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb,
                                                UInt32(MemoryLayout<AURenderCallbackStruct>.size)), noErr)
        XCTAssertEqual(VoiceMixHook.wrappedCallbacks, before)
    }

    /// The wrapped callback: WebRTC's runs first, then the sounds are added; the silence flag goes.
    func testTheWrapperAddsAfterWebRTCsCallback() throws {
        var desc = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_VoiceProcessingIO,
                                             componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        let component = try XCTUnwrap(AudioComponentFindNext(nil, &desc))
        var unit: AudioUnit?
        XCTAssertEqual(AudioComponentInstanceNew(component, &unit), noErr)
        let u = try XCTUnwrap(unit)
        defer { AudioComponentInstanceDispose(u) }
        let mix = TableSoundMix(decode: { _ in [Float](repeating: 0.25, count: 480) }, files: { ["s"] }, work: { $0() })
        mix.prepare()
        let previous = VoiceMixHook.mix
        VoiceMixHook.mix = mix
        defer { VoiceMixHook.mix = previous }

        var asbd = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
                                               mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                                               mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1,
                                               mBitsPerChannel: 16, mReserved: 0)
        XCTAssertEqual(VoiceMixHook.setProperty(u, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &asbd,
                                                UInt32(MemoryLayout<AudioStreamBasicDescription>.size)), noErr)
        // "WebRTC": fills 1000 and says silence
        let webrtc: AURenderCallback = { _, flags, _, _, frames, data in
            let list = UnsafeMutableAudioBufferListPointer(data!)
            let p = list[0].mData!.assumingMemoryBound(to: Int16.self)
            for i in 0..<Int(frames) { p[i] = 1000 }
            flags.pointee.insert(.unitRenderAction_OutputIsSilence)
            return noErr
        }
        var cb = AURenderCallbackStruct(inputProc: webrtc, inputProcRefCon: UnsafeMutableRawPointer(bitPattern: 1))
        let before = VoiceMixHook.wrappedCallbacks
        XCTAssertEqual(VoiceMixHook.setProperty(u, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb,
                                                UInt32(MemoryLayout<AURenderCallbackStruct>.size)), noErr)
        XCTAssertEqual(VoiceMixHook.wrappedCallbacks, before + 1)

        // the callback the unit now holds: the wrapper, with the unit's context
        let proc = VoiceMixHook.mixRender
        let refCon = Unmanaged.passUnretained(VoiceMixHook.context(u)).toOpaque()

        let frames = 4
        var samples = [Int16](repeating: 0, count: frames)
        var flags = AudioUnitRenderActionFlags()
        var stamp = AudioTimeStamp()
        func run() -> OSStatus {
            samples.withUnsafeMutableBytes { raw in
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(raw.count), mData: raw.baseAddress))
                return proc(refCon, &flags, &stamp, 0, UInt32(frames), &list)
            }
        }
        XCTAssertEqual(run(), noErr)
        XCTAssertEqual(samples, [1000, 1000, 1000, 1000], "nothing playing: WebRTC's own")
        XCTAssertTrue(flags.contains(.unitRenderAction_OutputIsSilence))
        XCTAssertTrue(mix.isLive, "the unit renders: sounds go to it")

        XCTAssertTrue(mix.play(file: "s", volume: 1))
        flags = []
        XCTAssertEqual(run(), noErr)
        XCTAssertEqual(samples, [Int16](repeating: 1000 + 8191, count: frames), "WebRTC's playout plus the sound")
        XCTAssertFalse(flags.contains(.unitRenderAction_OutputIsSilence), "not silent now")
    }

    /// Opt-in (`TEST_RUNNER_BAB_SOUND_PROBE=1`): a call on WebRTC's OWN audio device module
    /// (its real VoiceProcessingIO unit on the simulator's audio HAL, which is the Mac's): the
    /// hook wraps WebRTC's callback and the unit plays a clip through it. The tracks are
    /// disabled and the clip is silence, so nothing is heard.
    @MainActor
    func testWebRTCsOwnUnitPlaysTheSounds() async throws {
        guard ProcessInfo.processInfo.environment["BAB_SOUND_PROBE"] == "1" else { throw XCTSkip("opt-in: TEST_RUNNER_BAB_SOUND_PROBE=1") }
        let mix = TableSoundMix(decode: { _ in [Float](repeating: 0, count: 24_000) }, files: { ["quiet"] }, work: { $0() })
        mix.prepare()
        let previous = VoiceMixHook.mix
        VoiceMixHook.mix = mix
        defer { VoiceMixHook.mix = previous }
        XCTAssertTrue(VoiceDucking.install())
        XCTAssertTrue(VoiceMixHook.install())
        VoiceAudioSession.installWebRTCConfiguration()
        try VoiceAudioSession.shared.activate()
        defer { VoiceAudioSession.shared.deactivate() }
        RTCInitializeSSL()
        let factory = RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory())
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let a = try XCTUnwrap(factory.peerConnection(with: config, constraints: constraints, delegate: nil))
        let b = try XCTUnwrap(factory.peerConnection(with: config, constraints: constraints, delegate: nil))
        defer { a.close(); b.close() }
        let ta = factory.audioTrack(with: factory.audioSource(with: nil), trackId: "a")
        let tb = factory.audioTrack(with: factory.audioSource(with: nil), trackId: "b")
        ta.isEnabled = false
        tb.isEnabled = false
        a.add(ta, streamIds: ["s"])
        b.add(tb, streamIds: ["s"])
        let before = VoiceMixHook.wrappedCallbacks
        let offer = try await a.offer(for: constraints)
        try await a.setLocalDescription(offer)
        try await b.setRemoteDescription(offer)
        let answer = try await b.answer(for: constraints)
        try await b.setLocalDescription(answer)
        try await a.setRemoteDescription(answer)
        let end = Date().addingTimeInterval(8)
        while !mix.isLive, Date() < end { try await Task.sleep(nanoseconds: 100_000_000) }
        print("[VoiceMixProbe] wrapped \(VoiceMixHook.wrappedCallbacks - before) callback(s); live \(mix.isLive)")
        XCTAssertGreaterThan(VoiceMixHook.wrappedCallbacks, before, "WebRTC's render callback went through the hook")
        XCTAssertTrue(mix.isLive, "WebRTC's unit renders through the wrapper")
        XCTAssertTrue(mix.play(file: "quiet", volume: 1))
        try await Task.sleep(nanoseconds: 1_000_000_000)
        print("[VoiceMixProbe] voices left after 1 s: \(mix.voiceCount)")
        XCTAssertEqual(mix.voiceCount, 0, "the unit played the 0.5 s clip through")
    }
}
#endif
