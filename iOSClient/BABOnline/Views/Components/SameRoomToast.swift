import SwiftUI

/// Same room's note and hint (SameRoomNotices; docs/claude/voice.md "Same room"): a pill at the
/// top centre over whatever screen is up, with real buttons: "<name> marked you as in the same
/// room." [Undo], or "You and <name> look like you're on the same Wi-Fi. Sitting together?"
/// [Same room] [No thanks]. Not a modal and never focused: the table's bid clock runs on and the
/// chat keeps its keys. It waits while the server-error, connection or badge toast is up (the
/// same spot), and the voice panel tip waits while it shows. VoiceOver hears the words once
/// (SameRoomNotices). On the Mac the buttons are the system's small bordered ones. In the Duo's
/// book pose it stays on the left page (`FoldReader.bookHinge`), never across the hinge.
struct SameRoomToast: View {
    @ObservedObject var notices: SameRoomNotices = .shared
    @ObservedObject private var awards: BadgeAwards = .shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @State private var hingeTick = 0
    #endif

    /// The pill's widest (the badge toast's).
    static let maxWidth: CGFloat = BadgeToast.maxWidth

    var body: some View {
        GeometryReader { g in
            let _ = hingeRead
            let hinge = FoldReader.bookHinge(g)
            VStack(spacing: 0) {
                if let notice = notices.shown {
                    pill(notice)
                        .frame(maxWidth: min(Self.maxWidth, hinge.map { max(0, $0.lowerBound - 2 * Theme.Space.s4) } ?? .infinity))
                        .padding(.top, Theme.Space.s2)
                        .padding(.horizontal, Theme.Space.s4)
                        .transition(.motion(.move(edge: .top).combined(with: .opacity), reduceMotion: reduceMotion))
                        .id(notice.id)
                }
                Spacer(minLength: 0)
            }
            .frame(width: hinge.map { $0.lowerBound } ?? g.size.width, alignment: .top)
            .frame(maxWidth: .infinity, alignment: hinge == nil ? .center : .leading)
        }
        #if os(iOS)
        .modifier(HingeTick(tick: $hingeTick))
        #endif
        .animation(.easeInOut(duration: 0.3), value: notices.shown?.id)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        // one pill at a time in the top spot: a badge toast first, the voice tip after
        .onChange(of: awards.shown != nil, initial: true) { _, up in notices.cover(.badge, up) }
        .onChange(of: notices.shown != nil, initial: true) { _, up in VoicePanelTip.shared.cover(.sameRoom, up) }
        .onDisappear {
            notices.cover(.badge, false)
            VoicePanelTip.shared.cover(.sameRoom, false)
        }
    }

    /// Read so a hinge change re-evaluates the reader (HingeTick).
    private var hingeRead: Int {
        #if os(iOS)
        hingeTick
        #else
        0
        #endif
    }

    private func pill(_ notice: SameRoomNotices.Notice) -> some View {
        Group {
            if let secondary = notice.secondary {
                // the hint: its two buttons on their own line under the question
                VStack(alignment: .leading, spacing: Theme.Space.s2) {
                    noticeText(notice)
                    HStack(spacing: Theme.Space.s2) {
                        Spacer(minLength: 0)
                        button(secondary, primary: false) { notices.choose(.secondary) }
                            .accessibilityIdentifier("sameRoomNotice.secondary")
                        primaryButton(notice)
                    }
                }
            } else {
                // the note: its one Undo at the end of the text, one row
                HStack(spacing: Theme.Space.s3) {
                    noticeText(notice)
                    primaryButton(notice)
                }
            }
        }
        .padding(.horizontal, Theme.Space.s4)
        .padding(.vertical, 10)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.gold.opacity(0.6), lineWidth: 1))
        .elevation(Theme.Elevation.e2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sameRoomNotice")
    }

    private func noticeText(_ notice: SameRoomNotices.Notice) -> some View {
        Text(notice.text)
            .font(.callout.bold())
            .foregroundColor(Theme.textPrimary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("sameRoomNotice.text")
    }

    private func primaryButton(_ notice: SameRoomNotices.Notice) -> some View {
        button(notice.primary, primary: true) { notices.choose(.primary) }
            .fixedSize()
            .accessibilityIdentifier("sameRoomNotice.primary")
    }

    @ViewBuilder
    private func button(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        #if os(macOS)
        Button(title, action: action)
            .buttonStyle(.bordered)
            .controlSize(.small)
        #else
        Button(action: action) {
            Text(title)
                .font(.callout.weight(primary ? .bold : .regular))
                .padding(.horizontal, Theme.Space.s2)
                .frame(minHeight: Theme.hitTarget)
        }
        .buttonStyle(.bordered)
        .tint(primary ? Theme.gold : Theme.textSecondary)
        #endif
    }
}
