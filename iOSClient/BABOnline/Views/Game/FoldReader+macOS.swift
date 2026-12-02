#if os(macOS)
import SwiftUI

/// The macOS half of FoldReader.swift's HingeTick: a Mac has no hinge, so nothing ever bumps
/// the counter (the content as it is).
struct HingeTick: ViewModifier {
    @Binding var tick: Int

    func body(content: Content) -> some View {
        content
    }
}
#endif
