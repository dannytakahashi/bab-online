#if os(macOS)
import Foundation
import CoreAudio

typealias PlatformVoiceAudio = MacVoiceAudio

/// The macOS half of VoiceAudioRouting: there is no audio session to configure (WebRTC's macOS
/// audio device module opens the HAL devices itself, with software echo cancellation), so this
/// only follows the default input and output devices while a call runs, for the same
/// `voiceRouteChurn` telemetry as iOS. Voice stays off in the macOS app until the Mac PR that
/// proves it live (`VoiceChatManager.voiceDisabled`); restarting the local track on a device
/// change mid-call comes with it.
@MainActor
final class MacVoiceAudio: VoiceAudioRouting {
    static let shared = MacVoiceAudio()

    /// WebRTC's macOS module needs no configuration from the app.
    nonisolated static func installWebRTCConfiguration() {}
    /// No VoiceProcessingIO unit to rebind on macOS (iOS: `VoiceDucking.install()`).
    nonisolated static func installDucking() {}

    struct NoInputDevice: Error {}

    private var listening = false
    private var churn = RouteChurnMeter()
    /// Called on the main queue (the queue it is added with).
    private let listener: AudioObjectPropertyListenerBlock = { _, _ in
        MainActor.assumeIsolated { MacVoiceAudio.shared.devicesChanged() }
    }

    /// Follows the default devices; throws with no input device (a Mac mini with no
    /// microphone), so the manager listens only.
    func activate() throws {
        guard Self.defaultDevice(kAudioHardwarePropertyDefaultInputDevice) != nil else { throw NoInputDevice() }
        guard !listening else { return }
        listening = true
        for selector in Self.selectors {
            var address = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, listener)
        }
    }

    func deactivate() {
        guard listening else { return }
        listening = false
        churn = RouteChurnMeter()
        for selector in Self.selectors {
            var address = Self.address(selector)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, listener)
        }
    }

    private func devicesChanged() {
        guard listening else { return }
        if churn.record(reason: 0, at: ProcessInfo.processInfo.systemUptime) {
            let message = "over \(RouteChurnMeter.limit) default audio device changes in \(Int(RouteChurnMeter.window)) s while voice runs"
            print("[Voice] \(message)")
            ErrorReporter.shared.report(kind: "voiceRouteChurn", message: message)
        }
    }

    private static let selectors = [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice]

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    /// The default device for `selector` (nil: none).
    private static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        var address = address(selector)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }
}
#endif
