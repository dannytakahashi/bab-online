#if os(macOS)
import Combine
import CoreAudio
import Foundation

/// The Mac's table sounds duck while its microphone is live on a speaker (`SoundEchoPolicy`;
/// docs/claude/voice.md "macOS echo"). Live: a call holds the audio (`ownsAudioSession`) and I
/// am unmuted. The output is read when the microphone goes live and followed while it is (the
/// default output or input device changing, headphones in or out), never otherwise.
@MainActor
final class MacSoundDuck: ObservableObject, SoundDucking {
    /// The app's: the app's voice manager and CoreAudio.
    static let shared = MacSoundDuck(
        micLive: VoiceChatManager.shared.$ownsAudioSession
            .combineLatest(VoiceChatManager.shared.$isSelfMuted)
            .map { owns, muted in owns && !muted }
            .eraseToAnyPublisher(),
        watch: CoreAudioOutputWatch(),
        cancelled: NotificationCenter.default.publisher(for: MacVoiceDevice.modeChanged)
            .map { ($0.object as? MacVoiceIOPlan.Mode) ?? MacVoiceIOPlan.Mode.none }
            .prepend(MacVoiceDevice.shared.mode)
            .map { $0 == .voiceProcessing && TableSoundMix.isEnabled() }
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher())

    @Published private(set) var gain: Float = 1
    @Published private(set) var micLive = false
    @Published private(set) var output: SoundEchoPolicy.Output = .speakers
    /// The sounds are in Apple's reference (`SoundEchoPolicy.gain`'s `cancelled`).
    @Published private(set) var cancelled = false

    var gainPublisher: AnyPublisher<Float, Never> { $gain.removeDuplicates().eraseToAnyPublisher() }

    private let watch: MacOutputWatch
    private var cancellable: AnyCancellable?
    private var cancelledWatch: AnyCancellable?

    init(micLive: AnyPublisher<Bool, Never>, watch: MacOutputWatch,
         cancelled: AnyPublisher<Bool, Never> = Just(false).eraseToAnyPublisher()) {
        self.watch = watch
        cancellable = micLive.removeDuplicates().sink { [weak self] live in
            MainActor.assumeIsolated { self?.micChanged(live) }
        }
        cancelledWatch = cancelled.removeDuplicates().sink { [weak self] value in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.cancelled = value
                self.update()
            }
        }
    }

    private func micChanged(_ live: Bool) {
        micLive = live
        if live {
            output = watch.current()
            watch.start { [weak self] in
                guard let self, self.micLive else { return }
                self.output = self.watch.current()
                self.update()
            }
        } else {
            watch.stop()
        }
        update()
    }

    private func update() {
        let g = SoundEchoPolicy.gain(micLive: micLive, output: output, cancelled: cancelled)
        guard g != gain else { return }
        gain = g
        print("[Sound] table sounds at \(g == 1 ? "full volume" : "\(Int(g * 100))%") (mic \(micLive ? "live" : "off"), \(output)\(cancelled ? ", in voice processing's reference" : ""))")
    }
}

/// The default output device as `SoundEchoPolicy.Output` (MacSoundEchoTests: a fake).
@MainActor
protocol MacOutputWatch: AnyObject {
    func current() -> SoundEchoPolicy.Output
    /// Calls `changed` on the main queue whenever the output might have changed.
    func start(_ changed: @escaping @MainActor () -> Void)
    func stop()
}

/// CoreAudio: the default output's transport type and data source, and whether it is also the
/// default input; listens to both default devices and to the output's data source.
@MainActor
final class CoreAudioOutputWatch: MacOutputWatch {
    private var changed: (@MainActor () -> Void)?
    private var systemBlocks: [(AudioObjectPropertySelector, AudioObjectPropertyListenerBlock)] = []
    private var sourceBlock: (AudioDeviceID, AudioObjectPropertyListenerBlock)?

    func current() -> SoundEchoPolicy.Output {
        guard let out = Self.device(kAudioHardwarePropertyDefaultOutputDevice) else { return .speakers }
        let transport: UInt32 = Self.read(out, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal) ?? 0
        let source: UInt32? = Self.read(out, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput)
        let input = Self.device(kAudioHardwarePropertyDefaultInputDevice)
        return SoundEchoPolicy.output(transport: transport, dataSource: source, sameDeviceAsInput: input == out)
    }

    func start(_ changed: @escaping @MainActor () -> Void) {
        self.changed = changed
        guard systemBlocks.isEmpty else { return }
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice] {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                MainActor.assumeIsolated {
                    self?.followDataSource()
                    self?.changed?()
                }
            }
            var address = Self.address(selector, kAudioObjectPropertyScopeGlobal)
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block) == noErr {
                systemBlocks.append((selector, block))
            }
        }
        followDataSource()
    }

    func stop() {
        changed = nil
        for (selector, block) in systemBlocks {
            var address = Self.address(selector, kAudioObjectPropertyScopeGlobal)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
        }
        systemBlocks = []
        dropDataSource()
    }

    /// The current output's data source (headphones in or out on one device).
    private func followDataSource() {
        let out = Self.device(kAudioHardwarePropertyDefaultOutputDevice)
        if sourceBlock?.0 == out { return }
        dropDataSource()
        guard let out else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.changed?() } }
        var address = Self.address(kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput)
        if AudioObjectAddPropertyListenerBlock(out, &address, .main, block) == noErr { sourceBlock = (out, block) }
    }

    private func dropDataSource() {
        guard let (device, block) = sourceBlock else { return }
        var address = Self.address(kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput)
        AudioObjectRemovePropertyListenerBlock(device, &address, .main, block)
        sourceBlock = nil
    }

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func device(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        let id: AudioDeviceID? = read(AudioObjectID(kAudioObjectSystemObject), selector, kAudioObjectPropertyScopeGlobal)
        return id == nil || id == kAudioObjectUnknown ? nil : id
    }

    private static func read(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32? {
        var address = address(selector, scope)
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }
}
#endif
