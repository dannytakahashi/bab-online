#if os(macOS)
import Foundation
import CoreAudio

typealias PlatformVoiceAudio = MacVoiceAudio

/// The macOS half of VoiceAudioRouting: there is no audio session to configure (MacVoiceDevice, or WebRTC's macOS
/// module with macVoiceModule=webrtc, opens the default devices itself), so this
/// follows the default input and output devices while a call runs:
/// - every change feeds RouteChurnMeter, for the same `voiceRouteChurn` telemetry as iOS;
/// - a change makes every call again (`onDefaultDeviceChange`, the app's manager:
///   `VoiceChatManager.rebindAudioDevices`), since the module stays bound to the device it
///   opened until no stream is left. The input and the output of one switch (AirPods in) are
///   one rebind: the changes within `settle` of the first are coalesced.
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

    /// How long after a device change the rebind waits for the other kind's change.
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

    /// The app's manager makes its calls again on a default-device change mid-call.
    func follow(_ manager: VoiceChatManager) {
        onDefaultDeviceChange = { [weak manager] in manager?.rebindAudioDevices() }
    }

    /// Follows the default devices; throws with no input device (a Mac mini with no
    /// microphone), so the manager listens only.
    func activate() throws {
        guard hal.hasDefaultInput() else { throw NoInputDevice() }
        guard !listening else { return }
        listening = true
        hal.startListening { [weak self] kind in self?.devicesChanged(kind) }
    }

    /// The current default input and output devices' names (Settings > Sound & Voice, read-only: WebRTC
    /// M140's macOS audio module follows the system's defaults, so the app offers no picker).
    var routeDescription: MacAudioRoute { MacAudioRoute(hal: hal) }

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
            print("[Voice] Default \(kind) device changed mid-call: making the calls again")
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
    /// The default device's name (nil: none, or no name).
    func defaultDeviceName(_ kind: MacVoiceAudio.DeviceKind) -> String?
}

extension MacAudioHAL {
    /// A HAL that does not read names (a test's) has none.
    func defaultDeviceName(_ kind: MacVoiceAudio.DeviceKind) -> String? { nil }
}

/// The default input and output devices, as Settings > Sound & Voice shows them.
struct MacAudioRoute: Equatable {
    /// The default input's name; nil: no microphone (or it has no name).
    var input: String?
    /// The default output's name; nil: none.
    var output: String?

    init(input: String?, output: String?) {
        self.input = Self.clean(input)
        self.output = Self.clean(output)
    }

    @MainActor
    init(hal: MacAudioHAL) {
        self.init(input: hal.hasDefaultInput() ? hal.defaultDeviceName(.input) : nil,
                  output: hal.defaultDeviceName(.output))
    }

    static let noInput = "No microphone"
    static let noOutput = "No output device"

    /// The input's line.
    var inputText: String { input ?? Self.noInput }
    /// The output's line.
    var outputText: String { output ?? Self.noOutput }
    /// One line for both ("Microphone: <input>. Output: <output>."), VoiceOver's reading too.
    var summary: String { "Microphone: \(inputText). Output: \(outputText)." }

    private static func clean(_ name: String?) -> String? {
        guard let t = name?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}

/// Settings > Sound & Voice's devices, kept current while the tab shows: its own HAL listener (never the
/// call's, MacVoiceAudio's), started on appear and removed on disappear.
@MainActor
final class MacAudioRouteMonitor: ObservableObject {
    @Published private(set) var route: MacAudioRoute
    private let hal: MacAudioHAL
    private(set) var isFollowing = false

    init(hal: MacAudioHAL? = nil) {
        let hal = hal ?? CoreAudioHAL()
        self.hal = hal
        route = MacAudioRoute(hal: hal)
    }

    /// Reads the devices now and follows their changes.
    func start() {
        refresh()
        guard !isFollowing else { return }
        isFollowing = true
        hal.startListening { [weak self] _ in self?.refresh() }
    }

    func stop() {
        guard isFollowing else { return }
        isFollowing = false
        hal.stopListening()
    }

    func refresh() {
        let now = MacAudioRoute(hal: hal)
        if now != route { route = now }
    }
}

/// The system's HAL: `AudioObjectAddPropertyListenerBlock` on the system object's
/// `kAudioHardwarePropertyDefaultInputDevice` and `DefaultOutputDevice`.
@MainActor
final class CoreAudioHAL: MacAudioHAL {
    /// The blocks added, by selector (removed with the same block).
    private var blocks: [(AudioObjectPropertySelector, AudioObjectPropertyListenerBlock)] = []

    func hasDefaultInput() -> Bool { Self.defaultDevice(kAudioHardwarePropertyDefaultInputDevice) != nil }

    func defaultDeviceName(_ kind: MacVoiceAudio.DeviceKind) -> String? {
        let selector = kind == .input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice
        guard let device = Self.defaultDevice(selector) else { return nil }
        var address = Self.address(kAudioObjectPropertyName)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &name) {
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0)
        }
        guard status == noErr, let name else { return nil }
        return name.takeRetainedValue() as String
    }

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
