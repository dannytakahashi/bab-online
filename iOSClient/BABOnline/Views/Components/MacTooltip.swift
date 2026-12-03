import SwiftUI

extension View {
    /// A tooltip on the Mac (`.help`: shown under a resting pointer, and VoiceOver's help);
    /// nothing on iOS, where `.help` would add an accessibility hint the screens never had.
    @ViewBuilder
    func macTooltip(_ text: String) -> some View {
        #if os(macOS)
        help(text)
        #else
        self
        #endif
    }
}
