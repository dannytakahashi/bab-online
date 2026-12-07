#if os(macOS)
import SwiftUI

/// A tray that slides in from the window's trailing edge beside a `List` (owner 2026-12-06: in
/// the Players window "while the tray opens, the list of names is briefly pushed off to the
/// left, then snaps back. The list must not move at all ... only the tray animates").
///
/// Why not `.inspector` here: measured in the VM (MacTrayShiftUITests), AppKit's animated
/// inspector split moves a SwiftUI `List`'s centre to its new place while the list keeps its old
/// width until the slide ends, so the list's leading edge slid left by half the tray's width
/// (the Players list x 539 -> 379 at 842 pt) and jumped back at the end (539, 522 pt); the main
/// room's game list the same. No modifier on the list changed that (a leading frame, `minWidth:
/// 0`, `geometryGroup`, a nil transaction, other list styles, no NavigationStack); without the
/// animation AppKit grows the window instead of sliding a tray. A `Table` beside `.inspector`
/// narrows in place (the Leaderboard, the Admin window's Players), so those keep the system
/// inspector. Here SwiftUI lays both out: the list keeps its leading edge and narrows while the
/// tray moves in from the right, behind a hairline divider, and closing reverses it; with
/// Reduce Motion the tray appears and goes at once.
struct MacTray<Tray: View>: ViewModifier {
    @Binding var isPresented: Bool
    let width: CGFloat
    @ViewBuilder let tray: () -> Tray
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        HStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if isPresented {
                HStack(spacing: 0) {
                    Divider()
                    tray()
                        .frame(width: width)
                        .frame(maxHeight: .infinity)
                }
                .transition(.move(edge: .trailing))
            }
        }
        // the tray comes in from outside the window's edge: nothing of it shows past the window
        .clipped()
        // one container whether the tray shows or not: with the content alone, an identifier
        // set outside (the main room's `screen.mainRoom`) landed on the content's own element and
        // replaced its id (the empty room's `mainRoom.empty`, MacEmptyRoomUITests)
        .accessibilityElement(children: .contain)
        .animation(MacTrayRules.animation(reduceMotion: reduceMotion), value: isPresented)
    }
}

/// MacTray's numbers and rules (MacTrayShiftTests).
enum MacTrayRules {
    /// The slide: the system inspector's pace.
    static let duration: Double = 0.25

    /// The tray's animation; none with Reduce Motion.
    static func animation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: duration)
    }

    /// The main room chat's width (its inspector's ideal, 260 to 380 before).
    static let mainRoomChatWidth: CGFloat = 300
}

extension View {
    /// A trailing tray of `width` over the window's full height under the toolbar (MacTray).
    func macTray<Tray: View>(isPresented: Binding<Bool>, width: CGFloat, @ViewBuilder tray: @escaping () -> Tray) -> some View {
        modifier(MacTray(isPresented: isPresented, width: width, tray: tray))
    }
}
#endif
