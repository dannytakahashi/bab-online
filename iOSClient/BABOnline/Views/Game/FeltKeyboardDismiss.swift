import SwiftUI

/// While the game log's chat field has the keyboard (the open Duo's docked log, the drawer
/// elsewhere), a clear layer over the table pane: a touch on the felt puts the keyboard away and
/// does nothing else (owner 2026-12-06, the open Duo: "the keyboard can't be dismissed without
/// closing the side panel"). It takes the whole touch, so the scene never sees it: no card lifted
/// or played, no bid chosen, no avatar's profile, no corner button. Gone with the keyboard, so the
/// next tap acts as before. The log (docked or drawer) is not under it and stays open.
///
/// Any touch that ends, a tap or a short drag, dismisses (a drag on the felt with the keyboard up
/// would otherwise do nothing at all). Hidden from VoiceOver: the keyboard's own dismissal (the
/// two-finger scrub) is the accessible way, and the table's elements stay reachable under it.
/// The Mac has no layer: a click on the felt already ends editing there, as AppKit makes the
/// SKView the first responder.
struct FeltKeyboardDismiss: View {
    let dismiss: () -> Void

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .ignoresSafeArea()
            .gesture(DragGesture(minimumDistance: 0).onEnded { _ in dismiss() })
            .accessibilityHidden(true)
    }
}
