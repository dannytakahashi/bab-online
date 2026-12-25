import SwiftUI

/// Where the game screen draws my own mic (GameContainerView.micSpot; pure, for the tests).
enum MicSpot: Equatable {
    case none
    /// My seat's row (a seat holder, a lazy owner watching their seat).
    case seatRow
    /// Beside the spectator pill (a pure spectator not watching a hand).
    case pill
    /// Directly above the eye (a watcher, TableLayout.watcherCluster).
    case eye
    /// The vertical bar (VoiceBarButton): any of the above while the bar shows the table's
    /// controls (the iPhone Duo closed, open in landscape, book pose), below the accessibility
    /// text sizes.
    case bar

    /// - barControls: the vertical bar is in use and shows the table's items (in the game).
    /// - seatVoice: a seat's mic is up (voice running, not a pure spectator).
    /// - spectatorVoice: a pure spectator's mic is up (voiceSettings role spectator: a casual
    ///   game, a tournament table a member watches).
    /// - accessibilityText: an accessibility Dynamic Type size (AX1 to AX5). The bar then turns
    ///   a touch and hold on its items into the system's Large Content Viewer, and lifting the
    ///   finger fires the item's tap, so a hold on a bar mic would mute or unmute it (the owner's
    ///   rule, 2026-11-18: a hold is the panel only). The felt's mic stays there.
    static func of(barControls: Bool, seatVoice: Bool, pureSpectator: Bool, spectatorVoice: Bool, watching: Bool,
                   accessibilityText: Bool = false) -> MicSpot {
        let inBar = barHoldsMic(barControls: barControls, accessibilityText: accessibilityText)
        if seatVoice && !pureSpectator {
            if inBar { return .bar }
            return watching ? .none : .seatRow
        }
        if pureSpectator && spectatorVoice {
            if inBar { return .bar }
            return watching ? .eye : .pill
        }
        return .none
    }

    /// The pose puts my mic, whoever holds it, in the vertical bar whenever there is one: the bar
    /// shows the table's controls and the text is below the accessibility sizes. Independent of
    /// the voice state, so it is what my seat's row decides its voice slot by
    /// (`TableChrome.seatRowVoice`, owner 2026-12-02: no slot reserved for a mic drawn in the bar,
    /// and no jump when voice connects).
    static func barHoldsMic(barControls: Bool, accessibilityText: Bool) -> Bool {
        barControls && !accessibilityText
    }
}

/// The voice mic as a vertical bar item (the iPhone Duo's side column with the status bar:
/// closed, open in landscape, book pose; iOS 27.1), in place of the felt's VoiceMuteButton
/// (my seat's row, a spectator's pill, a watcher's spot above the eye; owner 2026-11-22).
///
/// A bar item gets no SwiftUI long press (the bar builds its own button), so it is a
/// `Menu` with a primary action: a tap mutes / unmutes (the first unmute asks for the mic,
/// as on the felt), touching and holding opens a one-item menu whose "Voice panel…" opens
/// the panel. The glyph shows the state, as the felt's circle does: the mic, the slashed mic
/// in the danger red while muted, the headphones once the mic was refused, and the mic in
/// the success green while I am talking (the felt's speaking ring).
struct VoiceBarButton: View {
    @ObservedObject var voiceManager = VoiceChatManager.shared
    let onPanel: () -> Void
    /// UI fixtures: draw the refused-mic (listen-only) state without a voice session.
    var forceListenOnly = false
    /// The accessibility identifier: the table's `voice.bar`; the Mac lobbies' toolbar mics keep
    /// their header mics' ids, the game lobby's `lobby.mic` and the tournament lobby's `tournament.mic`.
    var identifier = "voice.bar"

    /// This button on screen for the voice panel tip (VoicePanelTip).
    @State private var tipID = UUID()

    private var listenOnly: Bool { forceListenOnly || voiceManager.isListenOnly }
    private var muted: Bool { !listenOnly && voiceManager.isSelfMuted }
    private var speaking: Bool { !listenOnly && voiceManager.isSelfSpeaking && !voiceManager.isSelfMuted }

    #if os(macOS)
    /// The Mac's one name for it, as the Voice menu's item (title case, a Mac menu item).
    static let panelItem = "Voice Panel\u{2026}"
    /// VoiceOver's action for it: the menus' name without the ellipsis (review 2026-12-04).
    static let panelAction = "Voice Panel"
    #else
    static let panelItem = "Voice panel\u{2026}"
    static let panelAction = "Voice panel"
    #endif

    var body: some View {
        Menu {
            Button(action: openPanel) {
                Label(Self.panelItem, systemImage: "slider.horizontal.3")
            }
            // the Menu's tint (muted red, talking green) is the bar glyph's only, never the item's
            .tint(.primary)
        } label: {
            #if os(macOS)
            // a Mac toolbar draws this as a split control (an NSToolbarItem pop-up) whose click half
            // is an image button, and AppKit names an image button by its NSImage's description: an
            // SF Symbol's own is the symbol's name ("Studio microphone with a slash, filled"), and
            // SwiftUI's `.accessibilityLabel` on the Image never reaches it (2026-12-04 review). So
            // the image is an NSImage described by the mic's words (`MacMicImage`).
            Label {
                Text(label)
            } icon: {
                Image(nsImage: MacMicImage.image(symbol: symbol, description: label))
            }
            #else
            Label(label, systemImage: symbol)
            #endif
        } primaryAction: {
            tapped()
        }
        .tint(tint)
        .accessibilityLabel(label)
        .accessibilityHint(listenOnly ? "\(VoiceCopy.noMicHint) \(VoiceCopy.menuPanelHint)" : VoiceCopy.menuPanelHint)
        .accessibilityAction(named: Self.panelAction) { openPanel() }
        .accessibilityIdentifier(identifier)
        #if os(macOS)
        // the Mac's voice panel is a popover with its arrow on this toolbar mic (the table's, the
        // game lobby's and the tournament lobby's)
        .voicePanelAnchor(.toolbar)
        #endif
        .onAppear { reportToTip(visible: true) }
        .onChange(of: [voiceOn, listenOnly]) { _, _ in reportToTip(visible: true) }
        .onDisappear { reportToTip(visible: false) }
    }

    /// The glyph, as the felt button's (VoiceMuteButton).
    var symbol: String { Self.symbol(listenOnly: listenOnly, muted: voiceManager.isSelfMuted) }
    /// Muted red, talking green, else the bar's own colour.
    var tint: Color? { Self.tint(listenOnly: listenOnly, muted: voiceManager.isSelfMuted, speaking: voiceManager.isSelfSpeaking) }

    static func symbol(listenOnly: Bool, muted: Bool) -> String {
        listenOnly ? "headphones" : muted ? "mic.slash.fill" : "mic.fill"
    }

    static func tint(listenOnly: Bool, muted: Bool, speaking: Bool) -> Color? {
        if listenOnly { return nil }
        if muted { return Theme.danger }
        return speaking ? Theme.success : nil
    }

    private var label: String {
        if listenOnly { return VoiceCopy.noMic }
        return voiceManager.isSelfMuted ? "Unmute microphone" : "Mute microphone"
    }

    private var voiceOn: Bool {
        #if DEBUG
        return voiceManager.isActive || forceListenOnly || UIFixture.showsVoiceButton || UIFixture.showsSpectatorVoiceButton
        #else
        return voiceManager.isActive || forceListenOnly
        #endif
    }

    private func reportToTip(visible: Bool) {
        VoicePanelTip.shared.mic(tipID, visible: visible, voiceActive: voiceOn, listenOnly: listenOnly)
    }

    private func openPanel() {
        HapticManager.mediumImpact()
        VoicePanelTip.shared.panelOpened()
        onPanel()
    }

    private func tapped() {
        HapticManager.lightImpact()
        guard !forceListenOnly else { return }
        voiceManager.toggleSelfMute()
    }
}
