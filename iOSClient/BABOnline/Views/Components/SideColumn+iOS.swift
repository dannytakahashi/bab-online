#if os(iOS)
import SwiftUI

/// The open Duo's column of controls, drawn by the app on a wide iPad window (owner 2026-12-21; the
/// system's vertical bar is the Duo's hardware only): the way in or out in a circle on top, the rest
/// in one capsule under it, symbols only, at the window's trailing edge under the status bar. It is
/// a safe-area inset as wide as the Duo's, so a screen lays out beside it as it does beside the bar.
/// Which windows: `SideColumnRules.fits`; every other iPad window keeps its header and corner buttons.
extension View {
    /// `top`: the control on its own (a circle; a rounded pill where it has a word); `rest`: the
    /// capsule's. `shows`: the screen has controls now (without any, no column and no room for it:
    /// the results stay centred).
    func sideColumn<Top: View, Rest: View>(_ bar: VerticalBarContext, shows: Bool = true, showsRest: Bool = true,
                                           @ViewBuilder top: () -> Top, @ViewBuilder rest: () -> Rest) -> some View {
        safeAreaInset(edge: .trailing, spacing: 0) {
            if bar.drawsColumn && shows {
                VStack(spacing: Theme.Space.s4) {
                    VStack(spacing: 0) { top() }.sideColumnGlass()
                    if showsRest {
                        VStack(spacing: 0) { rest() }.sideColumnGlass()
                    }
                    Spacer(minLength: 0)
                }
                .labelStyle(.iconOnly)
                .menuStyle(.button)
                .buttonStyle(SideColumnButtonStyle())
                .font(.title3.weight(.medium))
                .foregroundStyle(Theme.textPrimary)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(.top, Theme.Space.s4)
                .frame(width: SideColumnRules.width)
                .frame(maxHeight: .infinity)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("sideColumn")
            }
        }
    }

    /// The column's pill: the system's glass (iOS 26), else the corner buttons' surface. A corner
    /// of half the control's side: a circle round one symbol, a capsule round several.
    @ViewBuilder fileprivate func sideColumnGlass() -> some View {
        let shape = RoundedRectangle(cornerRadius: SideColumnButtonStyle.side / 2, style: .continuous)
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            background(Theme.surface.opacity(0.9), in: shape)
        }
    }
}

/// A control in the column: its symbol in a 54 pt square, all of it tappable.
struct SideColumnButtonStyle: ButtonStyle {
    static let side: CGFloat = 54
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: Self.side, minHeight: Self.side)
            .contentShape(Rectangle())
            .hoverEffect(.highlight)
            .opacity(!isEnabled ? 0.35 : configuration.isPressed ? 0.6 : 1)
            .accessibilityShowsLargeContentViewer()
    }
}

/// A symbol with its word under it, both in the pill (the main room's New Game: a new
/// player needs to read it; owner 2026-11-16, 2026-12-21).
struct SideColumnWordLabel: View {
    let title: String
    let symbol: String
    let color: Color

    var body: some View {
        VStack(spacing: Theme.Space.s1) {
            Image(systemName: symbol)
            Text(title)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(color)
        .padding(.vertical, Theme.Space.s3)
        .frame(width: SideColumnRules.width - 10)
    }
}

/// Tells its content whether the app draws the column in this window, as it is resized or turned.
struct SideColumnReader<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content
    /// Starts from the last window measured, so a new screen's first frame is already right.
    @State private var drawsColumn = SideColumnRules.last

    var body: some View {
        content(drawsColumn)
            .onGeometryChange(for: Bool.self, of: { g in
                let i = g.safeAreaInsets
                return SideColumnRules.fits(CGSize(width: g.size.width + i.leading + i.trailing, height: g.size.height + i.top + i.bottom),
                                            device: .current)
            }) { fits in
                SideColumnRules.last = fits
                drawsColumn = fits
            }
    }
}
#endif
