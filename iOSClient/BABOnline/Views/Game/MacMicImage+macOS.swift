#if os(macOS)
import AppKit

/// The Mac toolbar mic's glyph: the SF Symbol as an NSImage whose accessibility description is the
/// mic's words, so the split control's click half reads "Unmute microphone" to VoiceOver (a
/// template image: the toolbar tints it as it tints the symbol).
enum MacMicImage {
    static func image(symbol: String, description: String) -> NSImage {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: description) ?? NSImage()
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }
}
#endif
