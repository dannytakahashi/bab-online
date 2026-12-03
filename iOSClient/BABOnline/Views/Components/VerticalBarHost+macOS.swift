#if os(macOS)
import SwiftUI

// The macOS half of VerticalBarHost.swift: the Mac has no vertical bar, so the host is the
// screen itself (`VerticalBarContext.none`) and the chrome changes nothing.

struct VerticalBarHost<Screen: View>: View {
    private let screen: (VerticalBarContext) -> Screen

    init(@ViewBuilder screen: @escaping (VerticalBarContext) -> Screen) {
        self.screen = screen
    }

    var body: some View {
        screen(.none)
    }
}

extension View {
    /// The identity: no navigation bar to show, hide or inset on macOS.
    func verticalBarChrome(_ context: VerticalBarContext, showsBarControls: Bool) -> some View {
        self
    }
}
#endif
