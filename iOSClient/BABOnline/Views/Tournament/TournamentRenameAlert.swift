import SwiftUI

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
    /// The name is focused and selected as the alert opens, so typing replaces it, as on the web.
    @State private var focus = TournamentRenameFocus()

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
                // an input method's letters are not cut under it: Save cuts what is left over
                let kept = TournamentRename.clipped(text)
                if kept != text, !focus.isComposing { draft = kept }
            }
            .onReceive(NotificationCenter.default.publisher(for: TournamentRenameFocus.notification)) { note in
                if isPresented { focus.take(note) }
            }
    }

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
