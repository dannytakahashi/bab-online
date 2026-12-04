#if os(macOS)
import AppKit
import SwiftUI

/// The macOS half of LobbyRowClicks.swift (the Apple platform rule: AppKit only in a whole-file
/// `#if os(macOS)` file): the card's clicks, their count and the card button's gate.
struct LobbyRowClicks: ViewModifier {
    let id: String
    let action: LobbyRowAction?
    let members: (() -> LobbyMembers?)?
    @Binding var selection: LobbySelection
    /// Runs the row's action; true when it went out (false: the session is not ready).
    let perform: (LobbyRowAction) -> Bool
    /// View Players' popover is up.
    @State private var showsPlayers = false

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
            // the card's button asks the card before it sends (a double click on Join joins once)
            .environment(\.lobbyCardButtonClick, { selection.buttonClick(id, count: MacClickCount.of(NSApp.currentEvent)) })
            .contentShape(Rectangle())
            // ONE single-click recognizer, its count read from the click's own event: every click
            // selects at once and a run's second click activates. Never a TapGesture(count: 2):
            // a button inside the row then waited for it to fail, so Join acted ~0.35 s after the
            // click (2026-12-04). Exclusive, so a click on the card's button is the button's
            // alone (measured in LobbyRowClicksMacTests: a simultaneous one saw them too).
            .gesture(TapGesture(count: 1).onEnded { click(MacClickCount.of(NSApp.currentEvent)) })
            // the card's own action, then View Players (one item each; a Full card has only
            // View Players). View Players only informs, so it stays on while the list waits for
            // the session (LobbyListView's `.disabled`), and so do the popover's rows.
            .contextMenu {
                if let action {
                    Button(action.title) { _ = perform(action) }
                }
                if members?() != nil {
                    Button(LobbyPlayersPopover.menuTitle) {
                        selection.select(id)
                        showsPlayers = true
                    }
                    .accessibilityIdentifier("lobby.menu.viewPlayers")
                    .environment(\.isEnabled, true)
                }
            }
            .popover(isPresented: $showsPlayers, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                // read again on every list update, so the popover follows the card
                if let list = members?() {
                    LobbyPlayersPopover(members: list)
                        .environment(\.isEnabled, true)
                }
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(action.map { "Double-click to \($0.title.lowercased())" } ?? "")
    }

    private func click(_ count: Int) {
        // the run ends only if the action went out: a double click on a Full card (no action)
        // or while the session is not ready leaves the next press free to send
        if case .activate = selection.click(id, count: count), let action, perform(action) { selection.acted() }
    }
}

/// The click count of the click being handled: a mouse event's `clickCount` (1, 2 on a double
/// click's second click, ...), else 1 (no event, or a key press: `clickCount` raises on a
/// non-mouse event), so a click that cannot be counted selects and never double-sends.
///
/// Only a mouse event being handled now counts. A press with no event of its own (VoiceOver's
/// VO-Space, Voice Control's "click Join": the accessibility press action) still sees
/// `NSApp.currentEvent` as the last mouse-up AppKit dequeued, which may be an earlier double
/// click's second click (count 2); read as 2, that press could be taken for a run's second
/// click and dropped (review, 2026-12-04). A click being dispatched is milliseconds old, so a
/// mouse event older than `maxAge` is such a stale one and counts as 1. NSEvent's timestamp is
/// seconds since startup on the same clock as `ProcessInfo.systemUptime` (mach_absolute_time,
/// as Carbon's GetCurrentEventTime); an event stamped after `now` counts as handled now.
enum MacClickCount {
    /// Older than this, a mouse event is not the one being handled (a main thread busy this long
    /// would also make a real second click count 1, so it is well above a dispatch's lag).
    static let maxAge: TimeInterval = 0.5

    static func of(_ event: NSEvent?, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Int {
        guard let event else { return 1 }
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            guard now - event.timestamp <= maxAge else { return 1 }
            return max(1, event.clickCount)
        default:
            return 1
        }
    }
}

extension EnvironmentValues {
    /// Inside a main-room card (`lobbyRowClicks`): the card's own button (Join, Rejoin,
    /// Spectate) calls it before it sends; false: this click's run already sent an action (the
    /// second click of a double click on the button). nil outside a card: the button sends.
    @Entry var lobbyCardButtonClick: (() -> Bool)? = nil
}
#endif
