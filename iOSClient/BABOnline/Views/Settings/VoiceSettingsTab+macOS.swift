#if os(macOS)
import SwiftUI
import AppKit
import AVFAudio

/// Voice: the microphone permission (with a link to its page in System Settings), the default
/// input and output devices as CoreAudio has them (read-only: WebRTC's macOS audio module uses
/// the system's defaults and follows a change mid-call, MacVoiceAudio), and how voice starts
/// muted (`VoiceChatManager.sessionUnmuted`).
struct VoiceSettingsTab: View {
    @StateObject private var devices = MacAudioRouteMonitor()
    @State private var permission = MicPermission.current

    var body: some View {
        Form {
            Section {
                LabeledContent("Microphone access") {
                    Text(permission.text)
                        .foregroundStyle(permission == .denied ? Theme.error : Theme.textSecondary)
                        .accessibilityIdentifier("settings.micPermission")
                }
                Link("Open System Settings…", destination: MicPermission.settingsURL)
                    .accessibilityIdentifier("settings.micSettings")
            } footer: {
                Text(permission.footer)
            }
            Section {
                LabeledContent("Input") {
                    Text(devices.route.inputText)
                        .accessibilityIdentifier("settings.voiceInput")
                }
                LabeledContent("Output") {
                    Text(devices.route.outputText)
                        .accessibilityIdentifier("settings.voiceOutput")
                }
            } header: {
                Text("Devices")
            } footer: {
                Text("Voice uses the devices chosen in System Settings > Sound, and follows a change during a call.")
            }
            Section {
                Text(VoiceSettingsCopy.muting)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Muting")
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

/// The microphone permission as Settings > Voice says it.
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
    /// The session mute (docs/claude/voice.md "Session mute"), and what keeps the mic live on the
    /// Mac (plan §3.8).
    static let muting = "Voice starts muted. Once you unmute, later games stay unmuted until you mute again, "
        + "quit or sign out. Switching to another app, hiding or minimizing the window keeps your microphone "
        + "live; the Mac's sleep, its screen lock and switching users mute it."
}
#endif
