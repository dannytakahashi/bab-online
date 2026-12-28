import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The host's rename: a centred alert with the name in one field, Cancel and Save (Return saves).
/// It goes when the choice does (the host role moved, the tournament began, the lobby went), and
/// Save waits for the session as the lobby's other actions do.
struct TournamentRenameAlert: ViewModifier {
    @Binding var isPresented: Bool
    let current: String
    /// The host may rename it now (`TournamentRename.offers`).
    let offers: Bool
    let canSend: Bool

    @State private var draft = ""
    @State private var focus = Focus()

    /// The alert's name is focused and selected once per alert: a field focused later (the chat's,
    /// as the alert goes) and a return from another app leave the words alone.
    private final class Focus {
        var awaited = false
        #if os(iOS)
        weak var field: UITextField?
        #endif
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { _, shown in
                if shown { draft = current }
                focus.awaited = shown
            }
            .onChange(of: offers) { _, offers in if !offers { isPresented = false } }
            .onDisappear { isPresented = false }
            .alert(TournamentRename.title, isPresented: $isPresented) {
                TextField(TournamentRename.field, text: $draft)
                    .accessibilityIdentifier("tournament.rename.field")
                Button(TournamentRename.cancel, role: .cancel) {}
                Button(TournamentRename.save, action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSend || TournamentRename.trimmed(draft).isEmpty)
            }
            .onChange(of: draft) { _, text in
                let kept = TournamentRename.clipped(text)
                if kept != text, !isComposing { draft = kept }
            }
            #if os(iOS)
            // typing replaces the old name, as on the web
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                guard isPresented, focus.awaited, let field = note.object as? UITextField else { return }
                focus.awaited = false
                focus.field = field
                DispatchQueue.main.async { field.selectAll(nil) }
            }
            #else
            // with Keyboard Navigation on, the alert's focus starts on Cancel: the name takes it,
            // and AppKit selects a text field's words as it does
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
                guard isPresented, focus.awaited, let window = note.object as? NSWindow,
                      window.sheetParent != nil else { return }
                focus.awaited = false
                DispatchQueue.main.async {
                    guard let field = Self.editableField(in: window.contentView) else { return }
                    window.makeFirstResponder(field)
                }
            }
            #endif
    }

    /// An input method is composing (pinyin's letters before the characters): its words are not cut
    /// under it; Save cuts what is left over.
    private var isComposing: Bool {
        #if os(iOS)
        focus.field?.markedTextRange != nil
        #else
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() ?? false
        #endif
    }

    #if os(macOS)
    private static func editableField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap { editableField(in: $0) }.first
    }
    #endif

    private func save() {
        guard offers, canSend, let name = TournamentRename.toSend(draft, current: current) else { return }
        TournamentEmitter.renameTournament(name)
    }
}

/// The pencil beside the tournament's name in the header (`tournament.rename`): a small glyph with a
/// full-size target that takes no room from the name.
struct TournamentRenameButton: View {
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "pencil")
                .font(.subheadline.bold())
                .foregroundColor(Theme.textSecondary)
                .contentShape(Rectangle().inset(by: -14))
        }
        .bareButtonStyle()
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .fixedSize()
        .accessibilityLabel(TournamentRename.title)
        .accessibilityIdentifier("tournament.rename")
        .accessibilityShowsLargeContentViewer {
            Label(TournamentRename.title, systemImage: "pencil")
        }
    }
}
