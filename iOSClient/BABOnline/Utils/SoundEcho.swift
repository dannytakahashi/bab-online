import Combine
import Foundation

/// The Mac's microphone hears the app's own table sounds (owner 2026-12-07: "when unmuted while
/// I'm on the mac client people hear an echo (the mic picking up the games sounds and other
/// speakers)"; docs/claude/voice.md "macOS echo"). WebRTC's software echo canceller on the Mac
/// (AEC3, in its audio processing; macOS has no VoiceProcessingIO unit in WebRTC's audio module)
/// cancels only what WebRTC itself plays, the far end's voices. The table sounds and the bid
/// tune play through AVAudioPlayer beside it, outside its reference, so a Mac on its speakers
/// sends them to everyone. So while the Mac's microphone is live on a speaker they play quieter.
/// iOS never ducks this way (its VoiceProcessingIO unit and `VoiceDucking` are unchanged).
enum SoundEchoPolicy {
    /// The table sounds' and the tune's gain while the microphone sends on a speaker (-12 dB).
    static let duckedGain: Float = 0.25

    /// Where the Mac plays: a speaker the microphone can hear, or something on the ears.
    enum Output: Equatable { case speakers, headphones }

    /// `cancelled`: the sounds play inside the voice-processing engine's own output (the Mac's
    /// `voiceProcessing` mode with `TableSoundMix` on), so Apple's canceller takes them out of
    /// the microphone and they keep their volume (measured out loud on the owner's MacBook Pro,
    /// 2026-12-07: docs/claude/voice.md "Table sounds in voice's output").
    static func gain(micLive: Bool, output: Output, cancelled: Bool = false) -> Float {
        micLive && output == .speakers && !cancelled ? duckedGain : 1
    }

    // CoreAudio's four-character codes (CoreAudio/AudioHardwareBase.h; MacSoundEchoTests holds
    // them to the SDK's constants), plain values so the rule stays pure.
    /// kAudioDeviceTransportTypeBuiltIn 'bltn'
    static let transportBuiltIn: UInt32 = 0x626C_746E
    /// kAudioDeviceTransportTypeBluetooth 'blue'
    static let transportBluetooth: UInt32 = 0x626C_7565
    /// kAudioDeviceTransportTypeBluetoothLE 'blea'
    static let transportBluetoothLE: UInt32 = 0x626C_6561
    /// The built-in output's headphone data source 'hdpn' (Apple silicon's "External Headphones"
    /// and an Intel Mac's Built-in Output with headphones in; its speakers are 'ispk')
    static let dataSourceHeadphones: UInt32 = 0x6864_706E

    /// The default output device as CoreAudio describes it: Bluetooth (AirPods, a headset), the
    /// headphone jack, or one device that is both the input and the output and is not built in (a
    /// USB or Bluetooth headset) is on the ears; anything else (the built-in speakers, a display,
    /// AirPlay, USB speakers, an unknown device) is a speaker, so an unknown device ducks.
    static func output(transport: UInt32, dataSource: UInt32?, sameDeviceAsInput: Bool) -> Output {
        if transport == transportBluetooth || transport == transportBluetoothLE { return .headphones }
        if dataSource == dataSourceHeadphones { return .headphones }
        if sameDeviceAsInput && transport != transportBuiltIn { return .headphones }
        return .speakers
    }
}

/// A gain on every sound besides the player's own volume (`SoundPlayer`): macOS's
/// `MacSoundDuck`; iOS has none (gain 1, the numbers of before).
@MainActor
protocol SoundDucking: AnyObject {
    var gain: Float { get }
    /// The gain now and every change (the tune, a long sound, follows mid-play).
    var gainPublisher: AnyPublisher<Float, Never> { get }
}
