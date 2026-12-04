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
        let text = "responder=\(owner) focus=\(focus) ring=\(k.showsRing ? 1 : 0) lifted=\(scene.handNode.liftedCardId ?? "-") first=\(first)"
        if text != tableKeys { tableKeys = text }
    }
}
#endif
#endif
