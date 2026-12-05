#if os(macOS)
#if DEBUG
import AppKit

extension TableDebugProbe {
    /// The probe "table.keys" (MacKeyboardPlayUITests): who has the keys, the hand's keyboard
    /// focus and ring, the lifted card and the key window's first responder's class.
    func updateKeys() {
        guard let scene = keysScene, scene.isSetUp else { return }
        let owner: String
        switch scene.keyFocusOwner() {
        case .table: owner = "table"
        case .nowhere: owner = "nowhere"
        case .elsewhere: owner = "elsewhere"
        }
        let k = scene.handNode.keyboard
        let focus: String
        switch k.focus {
        case .none: focus = "-"
        case .card(let id): focus = id
        case .announcer: focus = "announcer"
        }
        let first = (NSApp.keyWindow?.firstResponder).map { String(describing: type(of: $0)) } ?? "-"
        // which window has the keys, and the voice panel popover's own first responder
        let panel = VoicePanelPresenter.shared.openPopoverWindow
        let keyWindow = NSApp.keyWindow
        let key = keyWindow == nil ? "-" : keyWindow === scene.view?.window ? "table" : keyWindow === panel ? "panel" : "other"
        let panelFirst = (panel?.firstResponder).map { String(describing: type(of: $0)) } ?? "-"
        // the table window's first responder when it is a view: its class and whose window it is
        // in ("table", "panel": the voice popover's, "none", "other")
        var tableFirst = "-"
        if let window = scene.view?.window, let held = window.firstResponder as? NSView {
            let home = held.window === window ? "table" : held.window == nil ? "none" : held.window === panel ? "panel" : "other"
            tableFirst = "\(String(describing: type(of: held)))@\(home)"
        }
        let text = "responder=\(owner) focus=\(focus) ring=\(k.showsRing ? 1 : 0) lifted=\(scene.handNode.liftedCardId ?? "-") first=\(first)"
            + " key=\(key) panelFirst=\(panelFirst) tableFirst=\(tableFirst)"
        if text != tableKeys { tableKeys = text }
        // the trick review's popover settles after its show (its window, the key window)
        TrickReviewProbe.update(scene.trickReview)
    }
}
#endif
#endif
