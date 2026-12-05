#if os(macOS)
import SwiftUI

/// The voice panel's popover on the Mac (VoicePanelPresenter), with Control Center's Sound
/// module density: a "Voice Chat" heading, my own row (the mic, or the headphones after a refused
/// microphone) and its note, then one row per player (the speaking dot, the name, a slim volume
/// slider with its percent, the speaker that mutes them for me), then "Watching" and the
/// watchers' rows. The rules, words, accessibility labels and identifiers are the iOS sheet's
/// (VoicePanelSheet): "voice.panel.listenOnly", "voice.panel.note", "voice.volume.<name>",
/// "Mute <name>" / "Unmute <name>", "Mute microphone" / "Unmute microphone". No Done button: a
/// popover closes on Esc or a click outside.
struct VoicePanelPopoverContent: View {
    @ObservedObject var voiceManager = VoiceChatManager.shared
    var watching: Set<String> = []
    var forceListenOnly = false
    /// Esc (`onExitCommand`) where the system has not closed the popover itself.
    var close: () -> Void = {}

    /// Control Center's module width.
    static let width: CGFloat = 320
    /// More rows than this scroll inside `scrollHeight`.
    static let rowsBeforeScrolling = 9
    static let scrollHeight: CGFloat = 330
    /// The player's volume slider's width (the name takes the rest of the row).
    static let sliderWidth: CGFloat = 104

    private var listenOnly: Bool { forceListenOnly || voiceManager.isListenOnly }
    private var peerIds: [String] { voiceManager.peerInfos.keys.sorted() }
    private func isWatcher(_ id: String) -> Bool { voiceManager.peerInfos[id].map { watching.contains($0.username) } ?? false }

    var body: some View {
        let players = peerIds.filter { !isWatcher($0) }
        let watchers = peerIds.filter { isWatcher($0) }
        VStack(alignment: .leading, spacing: 0) {
            Text("Voice Chat")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("voice.panel.title")
                .padding(.bottom, 8)
            selfRow
            if listenOnly || voiceManager.isSelfMuted {
                Text(listenOnly ? VoiceCopy.deniedNote : VoiceCopy.mutedNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("voice.panel.note")
                    .padding(.top, 2)
                    .padding(.bottom, 4)
            }
            if !peerIds.isEmpty {
                Divider().padding(.vertical, 6)
                if peerIds.count + (watchers.isEmpty ? 0 : 1) > Self.rowsBeforeScrolling {
                    ScrollView { peerList(players, watchers) }
                        .frame(height: Self.scrollHeight)
                } else {
                    peerList(players, watchers)
                }
            }
        }
        .padding(14)
        .frame(width: Self.width, alignment: .leading)
        .background(VoicePanelPopoverWindowProbe().accessibilityHidden(true))
        .onExitCommand(perform: close)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voice.panel")
    }

    private func peerList(_ players: [String], _ watchers: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(players, id: \.self) { peerRow($0) }
            if !watchers.isEmpty {
                Text("Watching")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, players.isEmpty ? 0 : 6)
                ForEach(watchers, id: \.self) { peerRow($0, watcher: true) }
            }
        }
    }

    // MARK: - Rows

    private var selfRow: some View {
        HStack(spacing: 8) {
            speakingDot(!listenOnly && voiceManager.isSelfSpeaking && !voiceManager.isSelfMuted)
            Text("You").fontWeight(.medium)
            if listenOnly {
                Text(VoiceCopy.noMic.lowercased())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityIdentifier("voice.panel.listenOnly")
            }
            Spacer(minLength: 4)
            if listenOnly {
                // the mic was refused: a click asks again
                iconButton("headphones", tint: nil, label: VoiceCopy.noMic) {
                    guard !forceListenOnly else { return }
                    voiceManager.toggleSelfMute()
                }
                .accessibilityHint(VoiceCopy.noMicHint)
            } else {
                let muted = voiceManager.isSelfMuted
                iconButton(muted ? "mic.slash.fill" : "mic.fill", tint: muted ? .red : nil,
                           label: muted ? "Unmute microphone" : "Mute microphone") {
                    voiceManager.toggleSelfMute()
                }
            }
        }
        .frame(minHeight: 24)
    }

    @ViewBuilder
    private func peerRow(_ socketId: String, watcher: Bool = false) -> some View {
        if let info = voiceManager.peerInfos[socketId] {
            HStack(spacing: 8) {
                speakingDot(voiceManager.speakingPeers.contains(socketId))
                VStack(alignment: .leading, spacing: 0) {
                    Text(info.username)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if watcher || info.isUnavailable {
                        // "(watching)" and "voice unavailable" as the sheet says them
                        Text(info.isUnavailable ? "voice unavailable" : "(watching)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                SpokenSlider(value: volumeBinding(socketId), range: VoiceVolume.range, step: VoiceVolume.step,
                             label: "\(info.username) volume", spokenValue: VoiceVolume.percentText(info.volume),
                             identifier: "voice.volume.\(info.username)", isEnabled: !info.isUnavailable,
                             controlSize: .small)
                    .frame(width: Self.sliderWidth)
                #if DEBUG
                    // its words for the fixture UI tests (`XCUIElement.probeValue`), as the sheet's
                    .macContainerValueProbe("voice.volume.\(info.username)", VoiceVolume.percentText(info.volume))
                #endif
                Text(VoiceVolume.percentText(info.volume))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .trailing)
                    .accessibilityHidden(true)
                iconButton(info.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", tint: info.isMuted ? .red : nil,
                           label: info.isMuted ? "Unmute \(info.username)" : "Mute \(info.username)") {
                    voiceManager.togglePeerMute(socketId)
                }
            }
            .frame(minHeight: 24)
        }
    }

    /// A borderless symbol button, the system's look in a popover; its tooltip is its label.
    private func iconButton(_ symbol: String, tint: Color?, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(tint ?? .secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }

    private func volumeBinding(_ socketId: String) -> Binding<Double> {
        Binding(get: { voiceManager.peerInfos[socketId]?.volume ?? VoiceVolume.normal },
                set: { voiceManager.setPeerVolume(socketId, $0) })
    }

    private func speakingDot(_ isSpeaking: Bool) -> some View {
        Circle()
            .fill(isSpeaking ? Color.green : Color.secondary.opacity(0.3))
            .frame(width: 8, height: 8)
            .animation(.easeInOut(duration: Theme.Motion.base), value: isSpeaking)
            .accessibilityHidden(true)
    }
}
#endif
