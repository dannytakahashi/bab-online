import SwiftUI

/// Bottom sheet showing voice chat participants with mute controls, and Same room's button
/// once the server answered for this room (`SameRoomSync`; docs/claude/voice.md "Same room").
struct VoicePanelSheet: View {
    @ObservedObject var voiceManager = VoiceChatManager.shared
    @ObservedObject var sameRoom = SameRoomSync.shared
    @Environment(\.dismiss) private var dismiss
    /// The table's spectators (the spectator badge's names): their rows go under "Watching"
    /// with "(watching)" (1.2.2 (12), spectator voice). Empty in a lobby.
    var watching: Set<String> = []
    /// UI fixtures: show the listen-only self row without a voice session.
    var forceListenOnly = false

    private var listenOnly: Bool { forceListenOnly || voiceManager.isListenOnly }

    private var peerIds: [String] { voiceManager.peerInfos.keys.sorted() }
    private func isWatcher(_ id: String) -> Bool { voiceManager.peerInfos[id].map { watching.contains($0.username) } ?? false }

    var body: some View {
        #if os(macOS)
        // the Mac makes a NavigationView a sidebar split (the panel a 144 pt column with no
        // title, seen 2026-12-02 in the tart guest), and the sheet sizes to its content
        NavigationStack { panel }
            .sheetSizedOnMac()
        #else
        NavigationView { panel }
        #endif
    }

    private var panel: some View {
        List {
            // Self row
            HStack(spacing: Theme.Space.s3) {
                speakingDot(isSpeaking: !listenOnly && voiceManager.isSelfSpeaking && !voiceManager.isSelfMuted)

                Text("You")
                    .foregroundColor(Theme.textPrimary)
                    .fontWeight(.medium)

                if listenOnly {
                    Text(VoiceCopy.noMic.lowercased())
                        .font(.caption)
                        .foregroundColor(Theme.textSecondary)
                        .accessibilityIdentifier("voice.panel.listenOnly")
                }

                Spacer()

                if listenOnly {
                    // the mic was refused: a tap asks again
                    Button(action: {
                        HapticManager.lightImpact()
                        guard !forceListenOnly else { return }
                        voiceManager.toggleSelfMute()
                    }) {
                        Image(systemName: "headphones")
                            .foregroundColor(Theme.textSecondary)
                            .frame(width: Theme.hitTarget, height: Theme.hitTarget)
                    }
                    .borderlessOnMac()
                    .accessibilityLabel(VoiceCopy.noMic)
                    .accessibilityHint(VoiceCopy.noMicHint)
                } else {
                    Button(action: {
                        voiceManager.toggleSelfMute()
                        HapticManager.lightImpact()
                    }) {
                        Image(systemName: voiceManager.isSelfMuted ? "mic.slash.fill" : "mic.fill")
                            .foregroundColor(voiceManager.isSelfMuted ? Theme.error : Theme.textSecondary)
                            .frame(width: Theme.hitTarget, height: Theme.hitTarget)
                    }
                    .borderlessOnMac()
                    .accessibilityLabel(voiceManager.isSelfMuted ? "Unmute microphone" : "Mute microphone")
                }
            }
            .listRowBackground(Theme.surface)

            if listenOnly || voiceManager.isSelfMuted {
                Text(listenOnly ? VoiceCopy.deniedNote : VoiceCopy.mutedNote)
                    .font(.caption)
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("voice.panel.note")
                    .listRowBackground(Theme.surface)
            }

            // Peer rows: the players, then "Watching"
            ForEach(peerIds.filter { !isWatcher($0) }, id: \.self) { socketId in
                peerRow(socketId)
            }
            // the SFU room's members with no track (never unmuted): name and Same room only
            if sameRoom.available {
                ForEach(voiceManager.sfuMembersWithoutTrack.sorted(), id: \.self) { name in
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: Theme.Space.s3) {
                            speakingDot(isSpeaking: false)
                            nameWithTag(name)
                            Spacer()
                            sameRoomButton(name)
                        }
                        oldClientLine(name)
                    }
                    .listRowBackground(Theme.surface)
                }
            }
            let watchers = peerIds.filter { isWatcher($0) }
            if !watchers.isEmpty {
                Section(header: Text("Watching").foregroundColor(Theme.textSecondary)) {
                    ForEach(watchers, id: \.self) { socketId in
                        peerRow(socketId, watcher: true)
                    }
                }
            }
        }
        .groupedInsetList()
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Voice Chat")
        .inlineNavigationTitle()
        .toolbar {
            #if os(iOS)
            // an icon, so the closed Duo's vertical bar holds it, at the medium detent too (a text
            // Done stayed in the sheet's own navigation bar; owner 2026-12-18); the top left, as
            // every sheet's
            ToolbarItem(placement: .cancellationAction) {
                SheetCloseButton(identifier: "voice.panel.close") { dismiss() }
            }
            #else
            ToolbarItem(placement: .sheetDone) {
                Button("Done") { dismiss() }
            }
            #endif
        }
    }

    @ViewBuilder
    private func peerRow(_ socketId: String, watcher: Bool = false) -> some View {
                    if let info = voiceManager.peerInfos[socketId] {
                        VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: Theme.Space.s3) {
                            speakingDot(isSpeaking: voiceManager.speakingPeers.contains(socketId))

                            nameWithTag(info.username)

                            if watcher {
                                Text("(watching)")
                                    .font(.caption)
                                    .foregroundColor(Theme.textSecondary)
                            }

                            if info.isUnavailable {
                                // the connection failed after its one restart (VoiceRecovery)
                                Text("voice unavailable")
                                    .font(.caption)
                                    .foregroundColor(Theme.textSecondary)
                            }

                            Spacer()

                            Button(action: {
                                voiceManager.togglePeerMute(socketId)
                                HapticManager.lightImpact()
                            }) {
                                Image(systemName: info.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                    .foregroundColor(info.isMuted ? Theme.error : Theme.textSecondary)
                                    .frame(width: Theme.hitTarget, height: Theme.hitTarget)
                            }
                            .borderlessOnMac()
                            .accessibilityLabel(info.isMuted ? "Unmute \(info.username)" : "Mute \(info.username)")

                            sameRoomButton(info.username)
                        }
                        oldClientLine(info.username)
                        volumeRow(socketId, info)
                        }
                        .listRowBackground(Theme.surface)
                    }
    }

    /// This player's volume for me only, 0 to 200% (the web's per-peer slider): the remote
    /// track's source gain (`VoiceChatManager.setPeerVolume`), kept while the app runs.
    private func volumeRow(_ socketId: String, _ info: VoiceChatManager.PeerInfo) -> some View {
        HStack(spacing: Theme.Space.s2) {
            Image(systemName: "speaker.fill")
                .font(.caption)
                .foregroundColor(Theme.textSecondary)
                .accessibilityHidden(true)
            #if os(macOS)
            // the Mac's Slider speaks its raw number ("1.5"): SpokenSlider says "150%"
            SpokenSlider(value: volumeBinding(socketId), range: VoiceVolume.range, step: VoiceVolume.step,
                         label: "\(info.username) volume", spokenValue: VoiceVolume.percentText(info.volume),
                         identifier: "voice.volume.\(info.username)", isEnabled: !info.isUnavailable, tint: Theme.teamA)
            #if DEBUG
                // its words for the fixture UI tests (`XCUIElement.probeValue`): the slider's value is
                // the number, and XCUITest reads no value description
                .macContainerValueProbe("voice.volume.\(info.username)", VoiceVolume.percentText(info.volume))
            #endif
            #else
            Slider(value: volumeBinding(socketId), in: VoiceVolume.range, step: VoiceVolume.step)
                .tint(Theme.teamA)
                .disabled(info.isUnavailable)  // no audio to adjust until the peer's next offer
                .accessibilityLabel("\(info.username) volume")
                .accessibilityValue(VoiceVolume.percentText(info.volume))
                .accessibilityIdentifier("voice.volume.\(info.username)")
            #endif
            Text(VoiceVolume.percentText(info.volume))
                .font(.caption.monospacedDigit())
                .foregroundColor(Theme.textSecondary)
                .frame(minWidth: 44, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .padding(.leading, 10 + Theme.Space.s3)  // under the name, past the speaking dot
        .padding(.bottom, Theme.Space.s1)
    }

    private func volumeBinding(_ socketId: String) -> Binding<Double> {
        Binding(get: { voiceManager.peerInfos[socketId]?.volume ?? VoiceVolume.normal },
                set: { voiceManager.setPeerVolume(socketId, $0) })
    }

    // MARK: - Same room

    private func showsSameRoom(_ name: String) -> Bool {
        sameRoom.available && SameRoomState.isRowName(name)
    }

    /// The row's name, with "Same room" on a caption line under it while on (the person sits in
    /// my room: their voice is turned down here; the dot still lights). Under the name, as the
    /// Mac's caption, so a large text size never breaks the tag or squeezes the name.
    private func nameWithTag(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name)
                .foregroundColor(Theme.textPrimary)
            if showsSameRoom(name), sameRoom.isSameRoom(name) {
                Text(SameRoomCopy.tag)
                    .font(.caption)
                    .foregroundColor(Theme.textSecondary)
                    .accessibilityIdentifier("voiceSameRoom.tag.\(name)")
            }
        }
    }

    /// Mark or let go of this person (one action, one icon: the house, filled while on).
    @ViewBuilder
    private func sameRoomButton(_ name: String) -> some View {
        if showsSameRoom(name) {
            let on = sameRoom.isSameRoom(name)
            Button(action: {
                sameRoom.toggle(name)
                HapticManager.lightImpact()
            }) {
                Image(systemName: on ? "house.fill" : "house")
                    .foregroundColor(on ? Theme.teamA : Theme.textSecondary)
                    .frame(width: Theme.hitTarget, height: Theme.hitTarget)
                    .contentShape(Rectangle())
            }
            // its own hit area: a second default-style button in a List row fires with the
            // row's tap (the mute button keeps the row's tap, as before)
            .buttonStyle(.borderless)
            .accessibilityLabel(SameRoomCopy.label(name))
            .accessibilityValue(on ? "On" : "Off")
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityIdentifier("voiceSameRoom.\(name)")
        }
    }

    /// A grouped person whose app cannot turn me down: ask them by hand.
    @ViewBuilder
    private func oldClientLine(_ name: String) -> some View {
        if showsSameRoom(name), sameRoom.isSameRoom(name), sameRoom.capableOf(name) == false {
            Text(SameRoomCopy.oldClient(name))
                .font(.caption)
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 10 + Theme.Space.s3)  // under the name, past the speaking dot
                .padding(.bottom, Theme.Space.s1)  // clear of the volume slider under it
                .accessibilityIdentifier("voiceSameRoom.oldClient.\(name)")
        }
    }

    private func speakingDot(isSpeaking: Bool) -> some View {
        Circle()
            .fill(isSpeaking ? Theme.success : Theme.surfaceRaised)
            .frame(width: 10, height: 10)
            .animation(.easeInOut(duration: Theme.Motion.base), value: isSpeaking)
    }
}
