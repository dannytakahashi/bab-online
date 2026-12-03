#if os(macOS)
import AppKit
import SwiftUI

extension ExitIcon {
    /// The macOS half of the vertical bar's Exit image (the Mac has no vertical bar; the
    /// window toolbar's Exit uses it): the Exit symbol mirrored so its arrow points left, a
    /// template at the body text style's size (medium weight, bold with Bold Text). macOS has no
    /// Dynamic Type, so `dynamicTypeSize` changes nothing.
    static func barImage(dynamicTypeSize: DynamicTypeSize = .large, legibilityWeight: LegibilityWeight? = nil) -> NSImage {
        let bold = legibilityWeight == .bold
        let configuration = NSImage.SymbolConfiguration(pointSize: NSFont.preferredFont(forTextStyle: .body).pointSize,
                                                        weight: bold ? .bold : .medium, scale: .large)
        guard let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return NSImage() }
        let mirrored = NSImage(size: symbol.size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.translateBy(x: rect.width, y: 0)
            context.scaleBy(x: -1, y: 1)
            symbol.draw(in: rect)
            return true
        }
        mirrored.isTemplate = true
        return mirrored
    }
}
#endif
