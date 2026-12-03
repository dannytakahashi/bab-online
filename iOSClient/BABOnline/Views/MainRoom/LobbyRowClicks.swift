import SwiftUI

extension View {
    /// The Mac's row clicks on a main-room card (`LobbySelection`): a click selects it (tinted,
    /// and VoiceOver hears it selected), a double click runs `action` (the row's button, also
    /// offered in the row's context menu). Nothing on iOS, where a card is not selectable.
    @ViewBuilder
    func lobbyRowClicks(id: String, action: LobbyRowAction?, selection: Binding<LobbySelection>,
                        perform: @escaping (LobbyRowAction) -> Void) -> some View {
        #if os(macOS)
        modifier(LobbyRowClicks(id: id, action: action, selection: selection, perform: perform))
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct LobbyRowClicks: ViewModifier {
    let id: String
    let action: LobbyRowAction?
    @Binding var selection: LobbySelection
    let perform: (LobbyRowAction) -> Void

    private var selected: Bool { selection.isSelected(id) }

    func body(content: Content) -> some View {
        content
            .overlay {
                if selected {
                    Rectangle()
                        .fill(Theme.primary.opacity(0.16))
                        .overlay(alignment: .leading) { Rectangle().fill(Theme.primary).frame(width: 3) }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            // the double click first: its second click activates; every click selects at once
            // (simultaneous, so a single click never waits for a possible second)
            .gesture(TapGesture(count: 2).onEnded { click(2) })
            .simultaneousGesture(TapGesture(count: 1).onEnded { click(1) })
            .contextMenu {
                if let action {
                    Button(action.title) { perform(action) }
                }
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(action.map { "Double-click to \($0.title.lowercased())" } ?? "")
    }

    private func click(_ count: Int) {
        if case .activate = selection.click(id, count: count), let action { perform(action) }
    }
}
#endif
