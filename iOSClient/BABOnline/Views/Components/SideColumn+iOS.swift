#if os(iOS)
import SwiftUI

/// The open Duo's column of controls, drawn by the app on a wide iPad (the system's vertical bar is
/// the Duo's hardware only): one round button on top, the rest in one capsule under it, symbols
/// only, at the window's trailing edge. It is a safe-area inset, so a screen lays out beside it as
/// it does beside the Duo's bar.
enum SideColumn {
    static let width: CGFloat = 84
    static let glyph: CGFloat = 54

    static func fits(_ size: CGSize) -> Bool {
        DeviceClass.current == .pad && size.width > size.height && size.width >= 320 + 560 + width
    }
}

extension View {
    /// The screen's column controls (`top`: the one alone in its circle; `rest`: the capsule's).
    func sideColumn<Top: View, Rest: View>(_ bar: VerticalBarContext, shows: Bool = true, showsRest: Bool = true,
                                           @ViewBuilder top: () -> Top, @ViewBuilder rest: () -> Rest) -> some View {
        safeAreaInset(edge: .trailing, spacing: 0) {
            if bar.drawsColumn {
                VStack(spacing: Theme.Space.s4) {
                    if shows {
                        SideColumnPill { top() }
                        if showsRest { SideColumnPill { rest() } }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, Theme.Space.s4)
                .frame(width: SideColumn.width)
                .frame(maxHeight: .infinity)
            }
        }
    }
}

private struct SideColumnPill<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        let stack = VStack(spacing: 0) { content }
            .labelStyle(.iconOnly)
            .buttonStyle(SideColumnButtonStyle())
            .font(.title3.weight(.medium))
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        if #available(iOS 26.0, *) {
            stack.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            stack.background(Theme.surface.opacity(0.9), in: Capsule())
        }
    }
}

struct SideColumnButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: SideColumn.glyph, height: SideColumn.glyph)
            .contentShape(Rectangle())
            .opacity(!isEnabled ? 0.35 : configuration.isPressed ? 0.6 : 1)
    }
}
#endif
