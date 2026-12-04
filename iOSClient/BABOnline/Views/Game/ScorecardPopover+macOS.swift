#if os(macOS)
import SwiftUI
import AppKit

/// The mid-game scorecard on the Mac (owner 2026-12-04: "when clicking it the score card comes
/// up, but I have to click esc to close it, it should also be closable by clicking outside of
/// it"): a popover from what was clicked (the toolbar's score, or the score bar over the felt
/// with `MacScoreBar.enabled` off), its arrow on it. SwiftUI's popover on the Mac is AppKit's
/// transient NSPopover: a click anywhere outside it closes it, as does Escape (its close button
/// is the cancel action, `scorecard.close`). The scorecard's content and identifiers are the
/// sheet's (`ScorecardSheet`: the table opens at the hand in play, under its headings, and
/// follows the table live); the popover is `width` wide and its content's height, up to what the
/// window leaves (`maxHeight`), the rows scrolling inside beyond that. iOS keeps its sheet.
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

    /// The key window's content height (the window the click was in), else none.
    @MainActor
    static var windowHeight: CGFloat? {
        (NSApp.keyWindow ?? NSApp.mainWindow).map(\.contentLayoutRect.height)
    }
}

/// The popover's content: the scorecard at the popover's width, its close button over the top
/// trailing corner (as the profile popover's).
struct ScorecardPopoverContent: View {
    @ObservedObject var gameState: GameState
    let maxHeight: CGFloat
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScorecardSheet()
            .environmentObject(gameState)
            .frame(width: MacScorecardPopover.width)
            .frame(maxHeight: maxHeight)
            .overlay(alignment: .topTrailing) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("scorecard.close")
                .help("Close")
                .padding(Theme.Space.s2)
            }
            // one container, so the sheet's identifier stays off the close button
            .accessibilityElement(children: .contain)
    }
}

extension View {
    /// The scorecard as a popover from this view, its arrow on it (below it: the toolbar's
    /// score and the score bar are at the window's top).
    func scorecardPopover(isPresented: Binding<Bool>, gameState: GameState) -> some View {
        popover(isPresented: isPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            ScorecardPopoverContent(gameState: gameState,
                                    maxHeight: MacScorecardPopover.maxHeight(windowHeight: MacScorecardPopover.windowHeight))
        }
    }
}
#endif
