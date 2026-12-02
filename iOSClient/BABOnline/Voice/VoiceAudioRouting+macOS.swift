#if os(macOS)
import Foundation
import CoreAudio

typealias PlatformVoiceAudio = MacVoiceAudio

/// The macOS half of VoiceAudioRouting: there is no audio session to configure (WebRTC's macOS
/// audio device module opens the HAL devices itself, with software echo cancellation), so this
/// follows the default input and output devices while a call runs:
/// - every change feeds RouteChurnMeter, for the same `voiceRouteChurn` telemetry as iOS;
/// - a change restarts the local audio track (`onDefaultDeviceChange`, the app's manager:
///   `VoiceChatManager.restartLocalAudioTrack`), since the module may stay bound to the device
///   it opened. The input and the output of one switch (AirPods in) are one restart:
///   the changes within `settle` of the first are coalesced.
///
/// With no input device (a Mac mini with no microphone) `activate` throws, so the manager's
/// call goes on without its activation (it listens; nothing records).
@MainActor
final class MacVoiceAudio: VoiceAudioRouting {
    static let shared = MacVoiceAudio()

    /// WebRTC's macOS module needs no configuration from the app.
    nonisolated static func installWebRTCConfiguration() {}
    /// No VoiceProcessingIO unit to rebind on macOS (iOS: `VoiceDucking.install()`).
    nonisolated static func installDucking() {}

    struct NoInputDevice: Error {}

    /// The default device's two kinds, as RouteChurnMeter's reasons (its summary).
    enum DeviceKind: UInt { case input = 1, output = 2 }

    /// How long after a device change the restart waits for the other kind's change.
    static let settle: TimeInterval = 0.3

    private let hal: MacAudioHAL
    private let now: () -> TimeInterval
    private let after: (TimeInterval, @escaping @MainActor () -> Void) -> Void
    private let report: @MainActor (String) -> Void

    private(set) var listening = false
    private var churn = RouteChurnMeter()
    /// Bumped by `deactivate`, so a restart scheduled before it does nothing.
    private var generation = 0
    private var restartScheduled = false

    /// The restart a default-device change asks for (`follow`).
    var onDefaultDeviceChange: (@MainActor () -> Void)?

    /// For tests: the changes the meter holds (its window), and the restarts asked.
    var churnCount: Int { churn.times.count }
    private(set) var restartsAsked = 0

    /// `hal`: CoreAudio (MacVoiceRoutingTests: a fake). `after`: the coalescing timer.
    init(hal: MacAudioHAL? = nil,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         after: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, work in
             DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
         },
         report: @escaping @MainActor (String) -> Void = { _ = ErrorReporter.shared.report(kind: "voiceRouteChurn", message: $0) }) {
        self.hal = hal ?? CoreAudioHAL()
        self.now = now
        self.after = after
        self.report = report
    }

    /// The app's manager restarts its local track on a default-device change mid-call.
    func follow(_ manager: VoiceChatManager) {
        onDefaultDeviceChange = { [weak manager] in manager?.restartLocalAudioTrack() }
    }

    /// Follows the default devices; throws with no input device (a Mac mini with no
    /// microphone), so the manager listens only.
    func activate() throws {
        guard hal.hasDefaultInput() else { throw NoInputDevice() }
        guard !listening else { return }
        listening = true
        hal.startListening { [weak self] kind in self?.devicesChanged(kind) }
    }

    func deactivate() {
        guard listening else { return }
        listening = false
        generation &+= 1
        restartScheduled = false
        churn = RouteChurnMeter()
        hal.stopListening()
    }

    /// A default device changed (CoreAudio's listener, on the main queue).
    func devicesChanged(_ kind: DeviceKind) {
        guard listening else { return }
        if churn.record(reason: kind.rawValue, at: now()) {
            let message = "over \(RouteChurnMeter.limit) default audio device changes in \(Int(RouteChurnMeter.window)) s while voice runs (\(churn.summary))"
            print("[Voice] \(message)")
            report(message)
        }
        guard !restartScheduled else { return }
        restartScheduled = true
        let scheduled = generation
        after(Self.settle) { [weak self] in
            guard let self, self.generation == scheduled, self.listening else { return }
            self.restartScheduled = false
            self.restartsAsked += 1
            print("[Voice] Default \(kind) device changed mid-call: restarting the local track")
            self.onDefaultDeviceChange?()
        }
    }
}

/// CoreAudio's default-device calls MacVoiceAudio makes (MacVoiceRoutingTests: a fake HAL).
@MainActor
protocol MacAudioHAL: AnyObject {
    /// There is a default input device (a microphone).
    func hasDefaultInput() -> Bool
    /// Listens to the default input and output devices; `changed` runs on the main queue.
    func startListening(_ changed: @escaping @MainActor (MacVoiceAudio.DeviceKind) -> Void)
    /// Removes what `startListening` added.
    func stopListening()
}

/// The system's HAL: `AudioObjectAddPropertyListenerBlock` on the system object's
/// `kAudioHardwarePropertyDefaultInputDevice` and `DefaultOutputDevice`.
@MainActor
final class CoreAudioHAL: MacAudioHAL {
    /// The blocks added, by selector (removed with the same block).
    private var blocks: [(AudioObjectPropertySelector, AudioObjectPropertyListenerBlock)] = []

    func hasDefaultInput() -> Bool { Self.defaultDevice(kAudioHardwarePropertyDefaultInputDevice) != nil }

    func startListening(_ changed: @escaping @MainActor (MacVoiceAudio.DeviceKind) -> Void) {
        guard blocks.isEmpty else { return }
        let kinds: [(AudioObjectPropertySelector, MacVoiceAudio.DeviceKind)] = [
            (kAudioHardwarePropertyDefaultInputDevice, .input),
            (kAudioHardwarePropertyDefaultOutputDevice, .output),
        ]
        for (selector, kind) in kinds {
            // added on the main queue, so CoreAudio calls it there
            let block: AudioObjectPropertyListenerBlock = { _, _ in MainActor.assumeIsolated { changed(kind) } }
            var address = Self.address(selector)
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block) == noErr {
                blocks.append((selector, block))
            }
        }
    }

    func stopListening() {
        for (selector, block) in blocks {
            var address = Self.address(selector)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block)
        }
        blocks = []
    }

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
