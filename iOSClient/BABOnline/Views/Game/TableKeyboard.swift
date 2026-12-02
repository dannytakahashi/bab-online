import SwiftUI

/// My bid panel as the table's bare keys reach it (TableKeys, the Mac): what it offers, and its
/// own selection and Submit.
struct BidPanelKeyHandle {
    /// The panel's choices (its `selected` is read from `selection` at each key press).
    var panel: BidKeyEntry.Panel
    var selection: Binding<String?>
    var submit: () -> Void

    /// The panel with the selection shown now.
    var current: BidKeyEntry.Panel {
        var p = panel
        p.selected = selection.wrappedValue
        return p
    }
}

extension View {
    /// The table's bare keys (Mac, TableKeys; Views/Game/TableKeyboard+macOS.swift): M mutes,
    /// holding `` ` `` shows `voiceOverlay`, the bid panel's keys, Esc. Nothing on iOS.
    @ViewBuilder
    func tableKeys(scene: GameSKScene, voiceOn: Bool, voiceOverlay: Binding<Bool>) -> some View {
        #if os(macOS)
        modifier(TableKeysModifier(scene: scene, voiceOn: voiceOn, voiceOverlay: voiceOverlay))
        #else
        self
        #endif
    }

    /// My bid panel's keys (Mac): digits, B, Return and Esc choose and submit through the panel's
    /// own selection and Submit. `enabled` false (the watched seat's read-only panel) takes no
    /// keys. Nothing on iOS (`panel` is never built there).
    @ViewBuilder
    func bidPanelKeys(enabled: Bool, panel: @autoclosure () -> BidKeyEntry.Panel, selection: Binding<String?>,
                      submit: @escaping () -> Void) -> some View {
        #if os(macOS)
        modifier(BidPanelKeysModifier(enabled: enabled, panel: panel(), selection: selection, submit: submit))
        #else
        self
        #endif
    }
}
