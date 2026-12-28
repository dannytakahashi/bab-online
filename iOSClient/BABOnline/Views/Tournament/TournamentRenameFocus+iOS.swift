#if os(iOS)
import UIKit

/// The rename alert's field on iOS (TournamentRenameAlert): its words are selected as it first
/// takes the focus, once per alert, so a field focused later (the chat's, as the alert goes) is
/// left alone.
@MainActor
final class TournamentRenameFocus {
    static let notification = UITextField.textDidBeginEditingNotification

    var awaited = false
    private weak var field: UITextField?

    func take(_ note: Notification) {
        guard awaited, let field = note.object as? UITextField else { return }
        awaited = false
        self.field = field
        DispatchQueue.main.async { field.selectAll(nil) }
    }

    /// An input method is composing (pinyin's letters before the characters).
    var isComposing: Bool { field?.markedTextRange != nil }
}
#endif
