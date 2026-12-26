import SwiftUI

/// Where a screen's top controls go without a column of controls beside the content (iPhones, the open
/// Duo and the iPad in portrait): the side column turned on its side (SideColumn+iOS.swift), glass pills
/// of symbols with no rule under them. The open Duo keeps 82 pt clear across the window's top, yet its
/// clock fills only the trailing corner and iOS says how wide (`containerCornerInsets`; more while a
/// Live Activity shows), so there the pills sit beside the clock and the content starts right under it.
struct TopBand: Equatable {
    enum Mode: Equatable {
        /// The screen's own header row and rule (beside the closed Duo's bar or the iPad's column; the lobbies at the
        /// accessibility text sizes; the Mac never asks).
        case header
        /// The pills in the free strip beside the clock (the open Duo).
        case strip
        /// The pills in a row under the status bar, which spans the width (iPhones, the iPad).
        case row
    }

    var mode: Mode = .header
    /// The window's top safe-area inset: 82 on the open Duo, 32 on the iPad.
    var height: CGFloat = 0
    /// The width the clock takes at the strip's trailing end.
    var clock: CGFloat = 0
    /// The screen is one column, its chat under the content (compact width): one line divides the two.
    var stacked = false

    /// The least strip the pills fit in under the window's edge.
    static let leastStrip: CGFloat = 70

    /// `clock` nil: unknown (before iOS 26), so nothing goes beside it. `pills`: no column of
    /// controls beside the content. `wide`: regular width, the chat beside the content.
    static func of(height: CGFloat, clock: CGFloat?, pills: Bool, wide: Bool, device: DeviceClass) -> TopBand {
        guard pills, device != .mac else { return TopBand() }
        if wide, device == .phone, let clock, clock > 0, height >= leastStrip {
            return TopBand(mode: .strip, height: height, clock: clock)
        }
        return TopBand(mode: .row, height: height, stacked: !wide)
    }

    static func read(_ p: GeometryProxy, pills: Bool, wide: Bool) -> TopBand {
        #if os(iOS)
        var clock: CGFloat?
        if #available(iOS 26.0, *) {
            clock = p.containerCornerInsets.topTrailing.width
            #if DEBUG
            // `-uiStatusWidth 195`: as wide as with a Live Activity, which the simulator does not show
            clock = max(clock ?? 0, UserDefaults.standard.double(forKey: "uiStatusWidth"))
            #endif
        }
        return of(height: p.safeAreaInsets.top, clock: clock, pills: pills, wide: wide, device: .current)
        #else
        return TopBand()
        #endif
    }
}

enum TopPills {
    /// A pill's height, and the width of each symbol in a pill of several.
    static let side: CGFloat = 44
    static let cell: CGFloat = 48
    /// From the column's edges.
    static let edge: CGFloat = 16
    /// The clock's centre line in the strip: the pills and the titles sit on it.
    static let clockCentre: CGFloat = 48
    /// The row's air above and below; below, as much as under the strip's pills (70 to 82).
    static let gap: CGFloat = 12
    /// Clear air between "Chat" and the clock.
    static let titleClearance: CGFloat = 16
}

/// A control in a pill: its symbol in a cell, all of it tappable (as `SideColumnButtonStyle`).
struct TopPillButtonStyle: ButtonStyle {
    /// In a pill of several symbols; alone it is a circle.
    var several = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: several ? TopPills.cell : TopPills.side, height: TopPills.side)
            .contentShape(Rectangle())
            #if os(iOS)
            .hoverEffect(.highlight)
            #endif
            .opacity(!isEnabled ? 0.35 : configuration.isPressed ? 0.6 : 1)
            .accessibilityShowsLargeContentViewer()
    }
}

extension View {
    /// One pill round its controls (Labels, shown as symbols): the column's looks and glass.
    func topPill(several: Bool = false) -> some View {
        labelStyle(.iconOnly)
            .menuStyle(.button)
            .buttonStyle(TopPillButtonStyle(several: several))
            .font(.title3.weight(.medium))
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .modifier(TopPillGlass())
    }

    /// The line a screen's top controls or a column's title sit on: on the clock's centre line in the
    /// strip (it takes no height: what follows starts under the strip), else a row of its own.
    @ViewBuilder func topPillLine(_ top: TopBand) -> some View {
        let line = frame(maxWidth: .infinity, minHeight: TopPills.side).padding(.horizontal, TopPills.edge)
        if top.mode == .strip {
            let above = max(0, 2 * TopPills.clockCentre - top.height)
            line.frame(height: top.height - above)
                .padding(.top, above - top.height)
                .zIndex(1)
        } else {
            line.padding(.vertical, TopPills.gap)
                .zIndex(1)
        }
    }

    /// A scrolling column under a pill line: no rule, its top dissolves (nothing is drawn under the
    /// clock); `bottomToo`: a chat's messages dissolve over its field as well, the newest one resting clear
    /// of the fade (a margin, which `scrollTo` keeps; padding it does not). `.header`: unchanged.
    @ViewBuilder func fadesUnderTopPills(_ top: TopBand, bottomToo: Bool = false) -> some View {
        if top.mode == .header {
            self
        } else {
            contentMargins(.bottom, bottomToo ? TopPills.gap : 0, for: .scrollContent).mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: TopPills.gap)
                    Rectangle().ignoresSafeArea(.container, edges: bottomToo ? [] : .bottom)
                    if bottomToo {
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: TopPills.gap)
                    }
                }
            }
        }
    }
}

/// A chat's field and Send: `header` round them under a rule, or under top pills between the lines of
/// "Chat" and the messages with no rule, their foot level with the Ready button beside them.
struct ChatInputEdges: ViewModifier {
    let top: TopBand
    let header: CGFloat
    static let bottom = Theme.Space.s2

    func body(content: Content) -> some View {
        if top.mode == .header {
            content.padding(header)
        } else {
            content.padding(.horizontal, TopPills.edge).padding(.top, Theme.Space.s1).padding(.bottom, Self.bottom)
        }
    }
}

/// A lobby's header row: on the pills' line, else in its own padding above its rule.
struct LobbyTopLine: ViewModifier {
    let top: TopBand

    func body(content: Content) -> some View {
        if top.mode == .header { content.padding() } else { content.topPillLine(top) }
    }
}

private struct TopPillGlass: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content.background(Theme.surface.opacity(0.9), in: Capsule())
        }
        #else
        content
        #endif
    }
}

/// The rule over a chat: under its own header, or the one line between it and the content above it.
struct ChatTopRule: View {
    let top: TopBand

    var body: some View {
        if top.mode == .header || top.stacked { Divider().background(Theme.inputBorder, ignoresSafeAreaEdges: .vertical) }
    }
}

/// "Chat" over the chat column, level with the pills beside it (a line of its own under a stacked
/// screen's content); in the strip it and `online` (the
/// main room's count: the pill shows symbols only) give way to a clock widened by a Live Activity.
struct TopChatTitle: View {
    let top: TopBand
    var online: Int?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s2) {
                title
                if let online {
                    Text("\(online) online")
                        .font(.caption)
                        .foregroundColor(Theme.textSecondary)
                }
            }
            title
            Color.clear.frame(width: 0, height: 0)
        }
        .lineLimit(1)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, top.mode == .strip ? max(0, top.clock + TopPills.titleClearance - TopPills.edge) : 0)
        .modifier(TitleLine(top: top))
    }

    private struct TitleLine: ViewModifier {
        let top: TopBand
        func body(content: Content) -> some View {
            if top.stacked {
                content.padding(.horizontal, TopPills.edge).padding(.top, 10)
            } else {
                content.topPillLine(top)
            }
        }
    }

    private var title: some View {
        Text("Chat")
            .font(.headline)
            .foregroundColor(Theme.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }
}
