#if os(macOS)
import SwiftUI
import AppKit
import AVFAudio

/// Sound & Voice: one pane for what I hear and say.
///
/// Sound: the table's sounds and the bid clock's tune (SoundPlayer; "Table sounds" is the same
/// switch as the speaker in the game's inspector), and whether they play while another app is in
/// front (MacSoundPolicy).
///
/// Voice chat: nothing to set, so it is status. The microphone permission (with a link to its page in
/// System Settings), then the default input and output devices as CoreAudio has them (read-only:
/// WebRTC's macOS audio module uses the system's defaults and follows a change mid-call,
/// MacVoiceAudio). How voice starts muted (`VoiceChatManager.sessionUnmuted`) is the section's
/// footer: a paragraph with no control is footer text in a native Form.
struct SoundVoiceSettingsTab: View {
    @ObservedObject private var settings = MacSettings.shared
    @StateObject private var devices = MacAudioRouteMonitor()
    @State private var permission = MicPermission.current

    var body: some View {
        Form {
            Section {
                SoundVolumeRows()
                Toggle("Play table sounds when BAB Online isn't the active app", isOn: $settings.playsSoundsWhenInactive)
                    .accessibilityIdentifier("settings.soundsWhenInactive")
            } header: {
                Text("Sound")
            } footer: {
                Text(SoundSettingsCopy.footer)
            }
            Section {
                LabeledContent {
                    Text(permission.text)
                        .foregroundStyle(permission == .denied ? AnyShapeStyle(Theme.error) : AnyShapeStyle(.secondary))
                        .accessibilityIdentifier("settings.micPermission")
                } label: {
                    Text("Microphone access")
                    Text(permission.footer)
                }
                Link("Open System Settings\u{2026}", destination: MicPermission.settingsURL)
                    .accessibilityIdentifier("settings.micSettings")
                LabeledContent("Input") {
                    Text(devices.route.inputText)
                        .accessibilityIdentifier("settings.voiceInput")
                }
                LabeledContent("Output") {
                    Text(devices.route.outputText)
                        .accessibilityIdentifier("settings.voiceOutput")
                }
            } header: {
                Text("Voice chat")
            } footer: {
                VStack(alignment: .leading, spacing: Theme.Space.s2) {
                    Text(VoiceSettingsCopy.devices)
                    Text(VoiceSettingsCopy.muting)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            devices.start()
            permission = .current
        }
        .onDisappear { devices.stop() }
        // back from System Settings: the answer may have changed
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permission = .current
        }
    }
}

enum SoundSettingsCopy {
    /// The Sound section's footer: what the switch covers, and what always silences it.
    static let footer = "Card, turn and trick sounds, and the bid clock's tune. The speaker in the game's inspector is the same switch. "
        + "The Mac's sleep and screen lock always silence them."
}

/// The microphone permission as Settings > Sound & Voice says it.
enum MicPermission: Equatable {
    case undetermined, granted, denied

    static var current: MicPermission {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        default: return .undetermined
        }
    }

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!

    var text: String {
        switch self {
        case .undetermined: return "Not asked yet"
        case .granted: return "Allowed"
        case .denied: return "Not allowed"
        }
    }

    var footer: String {
        switch self {
        case .undetermined: return "BAB Online asks the first time you unmute in a game."
        case .granted: return "You can talk once you unmute."
        case .denied: return "You can still listen. Allow BAB Online under Microphone in System Settings to talk."
        }
    }
}

enum VoiceSettingsCopy {
    static let devices = "Voice uses the devices chosen in System Settings > Sound, and follows a change during a call."
    /// The session mute (docs/claude/voice.md "Session mute"), and what keeps the mic live on the
    /// Mac (plan §3.8).
    static let muting = "Voice starts muted. Once you unmute, later games stay unmuted until you mute again, "
        + "quit or sign out. Switching to another app, hiding or minimizing the window keeps your microphone "
        + "live; the Mac's sleep, its screen lock and switching users mute it."
}
#endif
