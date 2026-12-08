#if os(iOS)
import AudioToolbox
import AVFoundation
import Foundation
import os

/// The table sounds and the bid tune inside WebRTC's VoiceProcessingIO output during a call
/// (owner 2026-12-07, "yes do it on iPhone too"; docs/claude/voice.md "Table sounds in voice's
/// output"). Played by the app's own AVAudioPlayers they are "other audio" to that unit: ducked
/// (at Min since 1.2.6, `VoiceDucking`) and outside its echo canceller's reference, so a
/// loudspeaker sends them back into the microphone. Added to what WebRTC renders into the unit
/// they are part of the reference, cancelled like the other players' voices, and not ducked.
///
/// WebRTC sets its render callback and stream format on its unit with `AudioUnitSetProperty`
/// (`kAudioUnitProperty_SetRenderCallback` / `kAudioUnitProperty_StreamFormat`, input scope of
/// the output bus 0, `VoiceProcessingAudioUnit`). That symbol's pointer in the WebRTC image is
/// pointed here (`VoiceDucking.rebind`, as its two ducking hooks): for a VoiceProcessingIO unit
/// the stream format is remembered and the callback is wrapped, so WebRTC's callback fills the
/// buffer first and `TableSoundMix` adds the sounds after it. Every other call goes to
/// AudioToolbox unchanged. Not found (another WebRTC build): nothing is rebound and the sounds
/// stay on their players, as before.
enum VoiceMixHook {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var installed: Bool?
    nonisolated(unsafe) private static var contexts: [UnsafeMutableRawPointer: Context] = [:]
    /// Replaced contexts, kept: the audio thread may still be in one.
    nonisolated(unsafe) private static var retired: [Context] = []
    nonisolated(unsafe) private static var wrapped = 0
    nonisolated(unsafe) private static var target: TableSoundMix = .shared

    /// The mix new units' callbacks add (tests: one fed silent clips).
    static var mix: TableSoundMix {
        get { lock.lock(); defer { lock.unlock() }; return target }
        set { lock.lock(); target = newValue; lock.unlock() }
    }

    /// Rebinds the WebRTC image's AudioUnitSetProperty. Idempotent; true once rebound.
    @discardableResult
    static func install() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let installed { return installed }
        let counts = VoiceDucking.rebind(in: VoiceDucking.imageSuffix, hookAddresses)
        let ok = (counts["_AudioUnitSetProperty"] ?? 0) > 0
        installed = ok
        if ok { target.prepare() }
        NSLog("%@", ok ? "[Voice] sound mix hook installed \(counts)" : "[Voice] sound mix hook not installed \(counts): table sounds stay on their players")
        return ok
    }

    static var hookAddresses: [String: UnsafeMutableRawPointer] {
        ["_AudioUnitSetProperty": unsafeBitCast(hookedSetProperty, to: UnsafeMutableRawPointer.self)]
    }

    /// For tests and the log: render callbacks wrapped so far.
    static var wrappedCallbacks: Int { lock.lock(); defer { lock.unlock() }; return wrapped }

    /// One VoiceProcessingIO unit: WebRTC's callback and the output format it set. Never freed
    /// (the audio thread may hold it; a few per call at most).
    final class Context: @unchecked Sendable {
        struct Format { var rate: Double; var channels: Int; var int16: Bool; var float: Bool; var interleaved: Bool }
        let mix: TableSoundMix
        var proc: AURenderCallback?
        var refCon: UnsafeMutableRawPointer?
        let format = OSAllocatedUnfairLock<Format?>(initialState: nil)
        init(mix: TableSoundMix) { self.mix = mix }

        /// After WebRTC's callback: the sounds added to `data` (`frames` frames).
        func add(_ data: UnsafeMutablePointer<AudioBufferList>, frames: Int,
                 flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>) {
            guard let f = format.withLockIfAvailable({ $0 }) ?? nil, f.rate > 0, f.int16 || f.float else { return }
            let list = UnsafeMutableAudioBufferListPointer(data)
            guard let first = list.first, let bytes = first.mData else { return }
            let channels = f.interleaved ? max(1, Int(first.mNumberChannels)) : 1
            let sampleBytes = f.int16 ? 2 : 4
            guard Int(first.mDataByteSize) >= frames * channels * sampleBytes else { return }
            let added = f.int16
                ? mix.mix(into: bytes.assumingMemoryBound(to: Int16.self), frames: frames, channels: channels, rate: f.rate)
                : mix.mix(into: bytes.assumingMemoryBound(to: Float.self), frames: frames, channels: channels, rate: f.rate)
            guard added else { return }
            // WebRTC marks a buffer it left silent; it is not now
            flags.pointee.remove(.unitRenderAction_OutputIsSilence)
            // the other channels of a non-interleaved list: the same mono signal
            for i in 1..<max(1, list.count) where list[i].mDataByteSize == first.mDataByteSize {
                if let d = list[i].mData { memcpy(d, bytes, Int(first.mDataByteSize)) }
            }
        }
    }

    /// The unit's context; `fresh` replaces it (a callback set: WebRTC sets its callback before
    /// the format, and a disposed unit's address can come back as a new unit's).
    static func context(_ unit: AudioUnit, fresh: Bool = false) -> Context {
        let key = UnsafeMutableRawPointer(unit)
        lock.lock()
        defer { lock.unlock() }
        if let c = contexts[key] {
            guard fresh else { return c }
            retired.append(c)
        }
        let c = Context(mix: target)
        // a format set before the callback carries over (WebRTC's own unit sets it after)
        if let old = contexts[key] { c.format.withLock { $0 = old.format.withLock { $0 } } }
        contexts[key] = c
        return c
    }

    static func format(of asbd: AudioStreamBasicDescription) -> Context.Format? {
        guard asbd.mFormatID == kAudioFormatLinearPCM, asbd.mSampleRate > 0, asbd.mChannelsPerFrame > 0 else { return nil }
        let float = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0 && asbd.mBitsPerChannel == 32
        let int16 = asbd.mFormatFlags & kAudioFormatFlagIsFloat == 0 && asbd.mBitsPerChannel == 16
            && asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0
        guard float || int16 else { return nil }
        return .init(rate: asbd.mSampleRate, channels: Int(asbd.mChannelsPerFrame), int16: int16, float: float,
                     interleaved: asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0)
    }

    // MARK: - The hooks (C functions: no captures)

    private typealias SetProperty = @convention(c) (AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement,
                                                    UnsafeRawPointer?, UInt32) -> OSStatus

    /// WebRTC's AudioUnitSetProperty.
    private static let hookedSetProperty: SetProperty = { unit, id, scope, element, data, size in
        VoiceMixHook.setProperty(unit, id, scope, element, data, size)
    }

    static func setProperty(_ unit: AudioUnit, _ id: AudioUnitPropertyID, _ scope: AudioUnitScope, _ element: AudioUnitElement,
                            _ data: UnsafeRawPointer?, _ size: UInt32) -> OSStatus {
        let ours = scope == kAudioUnitScope_Input && element == 0 && data != nil
            && (id == kAudioUnitProperty_SetRenderCallback || id == kAudioUnitProperty_StreamFormat)
            && VoiceDucking.isVoiceProcessing(unit)
        guard ours, let data else { return AudioUnitSetProperty(unit, id, scope, element, data, size) }
        if id == kAudioUnitProperty_StreamFormat, size >= UInt32(MemoryLayout<AudioStreamBasicDescription>.size) {
            let ctx = context(unit)
            let status = AudioUnitSetProperty(unit, id, scope, element, data, size)
            if status == noErr {
                let f = format(of: data.load(as: AudioStreamBasicDescription.self))
                ctx.format.withLock { $0 = f }
            }
            return status
        }
        guard id == kAudioUnitProperty_SetRenderCallback, size >= UInt32(MemoryLayout<AURenderCallbackStruct>.size) else {
            return AudioUnitSetProperty(unit, id, scope, element, data, size)
        }
        let given = data.load(as: AURenderCallbackStruct.self)
        // a callback removed, or one with no refCon to hand back: passed on unchanged
        guard let proc = given.inputProc, given.inputProcRefCon != nil else {
            return AudioUnitSetProperty(unit, id, scope, element, data, size)
        }
        let ctx = context(unit, fresh: true)
        ctx.proc = proc
        ctx.refCon = given.inputProcRefCon
        var wrapper = AURenderCallbackStruct(inputProc: mixRender, inputProcRefCon: Unmanaged.passUnretained(ctx).toOpaque())
        let status = AudioUnitSetProperty(unit, id, scope, element, &wrapper, UInt32(MemoryLayout<AURenderCallbackStruct>.size))
        if status == noErr {
            lock.lock(); wrapped += 1; let n = wrapped; lock.unlock()
            NSLog("[Voice] table sounds mixed into VoiceProcessingIO (%d)", n)
        }
        return status
    }

    /// The wrapped callback: WebRTC's, then the sounds (its refCon: the unit's `Context`).
    static let mixRender: AURenderCallback = { refCon, flags, stamp, bus, frames, data in
        let ctx = Unmanaged<Context>.fromOpaque(refCon).takeUnretainedValue()
        guard let proc = ctx.proc, let inner = ctx.refCon else { return noErr }
        let status = proc(inner, flags, stamp, bus, frames, data)
        if status == noErr, let data { ctx.add(data, frames: Int(frames), flags: flags) }
        return status
    }
}
#endif
