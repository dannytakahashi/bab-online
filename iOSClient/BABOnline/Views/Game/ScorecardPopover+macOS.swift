#if os(macOS)
import SwiftUI
import AppKit

/// The mid-game scorecard on the Mac (owner 2026-12-04: "when clicking it the score card comes
/// up, but I have to click esc to close it, it should also be closable by clicking outside of
/// it"): a popover from what was clicked (the toolbar's score, or the score bar over the felt
/// with `MacScoreBar.enabled` off), its arrow on it. SwiftUI's popover on the Mac is AppKit's
/// transient NSPopover: a click anywhere outside it closes it, as does Escape (a hidden cancel
/// action: a transient popover has no close button, as the system's own). The scorecard's
/// content and identifiers are the sheet's (`ScorecardSheet`: the table opens at the hand in
/// play, under its headings, and follows the table live); the popover is `width` wide and its
/// content's height, up to what the table's window leaves (`maxHeight`), the rows scrolling
/// inside beyond that. iOS keeps its sheet.
enum MacScorecardPopover {
    /// The sheet's width on the Mac (`MacSheet.minSize`): a team game's and Get Your Bid's
    /// columns whole, the names on two lines at most.
    static let width: CGFloat = MacSheet.minSize.width
    /// Never shorter than this (the title and a few rows).
    static let minHeight: CGFloat = 220
    /// What the window keeps beside the popover: the toolbar it hangs from, its arrow, a margin
    /// under it.
    static let windowMargin: CGFloat = 90

    /// The tallest the popover is in a window whose content is `windowHeight` tall.
    static func maxHeight(windowHeight: CGFloat?) -> CGFloat {
        max(minHeight, (windowHeight ?? MacWindow.minSize.height) - windowMargin)
    }

    /// A click on the score while the popover is up: its mouse-down closes the transient
    /// popover, and its mouse-up (the tap) must not open it again. An open within `reopenGuard`
    /// of the popover closing is that click's.
    static let reopenGuard: TimeInterval = 0.4
    @MainActor static var closedAt = Date.distantPast

    @MainActor
    static func mayOpen(now: Date = Date()) -> Bool {
        now.timeIntervalSince(closedAt) >= reopenGuard
    }
}

/// The window the popover's anchor is in (the table's window), read once it is in one: never
/// the key window, which is the popover's own once it is up (reading that shrank the popover
/// by its margin at every store update). Before the anchor is in a window, the main window (a
/// popover's window never becomes main).
final class AnchorWindow {
    weak var window: NSWindow?
    /// Its content's height (none before the anchor is in a window and with no main window).
    @MainActor
    var height: CGFloat? { (window ?? NSApp.mainWindow).map(\.contentLayoutRect.height) }
}

private struct AnchorWindowReader: NSViewRepresentable {
    let anchor: AnchorWindow

    final class Reader: NSView {
        var anchor: AnchorWindow?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { anchor?.window = window }
        }
    }

    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.anchor = anchor
        return view
    }

    func updateNSView(_ view: Reader, context: Context) {
        view.anchor = anchor
        if let window = view.window { anchor.window = window }
    }
}

/// The popover's content: the scorecard at the popover's width, Escape closing it: the hidden
/// cancel action while the popover is key, and `EscapeMonitor` while it is not (the chat field
/// keeps the cursor when the score is clicked after Opt-Cmd-I, and its window took the Escape).
struct ScorecardPopoverContent: View {
    @ObservedObject var gameState: GameState
    let maxHeight: CGFloat
    @Environment(\.dismiss) private var dismiss
    @State private var escape = EscapeMonitor()

    var body: some View {
        ScorecardSheet()
            .environmentObject(gameState)
            .frame(width: MacScorecardPopover.width)
            .frame(maxHeight: maxHeight)
            .background {
                // Escape: a cancel action with nothing drawn and no focus (no focus ring)
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.plain)
                    .focusable(false)
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
            .onAppear { escape.start { dismiss() } }
            .onDisappear { escape.stop() }
    }
}

/// Escape closes the popover whichever window is key: a local monitor of the app's key-downs
/// while it is up (a bare Escape is consumed, any other key passes on).
@MainActor
final class EscapeMonitor {
    private var monitor: Any?

    func start(_ close: @escaping @MainActor () -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard Self.isBareEscape(event) else { return event }
            MainActor.assumeIsolated { close() }
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    nonisolated static func isBareEscape(_ event: NSEvent) -> Bool {
        event.keyCode == 53 && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
    }
}

private struct ScorecardPopoverModifier: ViewModifier {
    @Binding var isPresented: Bool
    let gameState: GameState
    @State private var anchor = AnchorWindow()

    func body(content: Content) -> some View {
        content
            .background(AnchorWindowReader(anchor: anchor))
            .popover(isPresented: Binding(get: { isPresented }, set: { shown in
                if !shown { MacScorecardPopover.closedAt = Date() }
                isPresented = shown
            }), attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                ScorecardPopoverContent(gameState: gameState,
                                        maxHeight: MacScorecardPopover.maxHeight(windowHeight: anchor.height))
            }
    }
}

extension View {
    /// The scorecard as a popover from this view, its arrow on it (below it: the toolbar's
    /// score and the score bar are at the window's top).
    func scorecardPopover(isPresented: Binding<Bool>, gameState: GameState) -> some View {
        modifier(ScorecardPopoverModifier(isPresented: isPresented, gameState: gameState))
    }
}
#endif
