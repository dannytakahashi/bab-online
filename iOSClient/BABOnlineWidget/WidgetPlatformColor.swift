import SpriteKit

// Generated/Theme.swift's `uiColor` names the app's PlatformColor (Platform/PlatformTypes.swift,
// which uses API extensions may not); the widget draws with `color` only.
typealias PlatformColor = SKColor

extension SKColor {
    static func token(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) -> SKColor {
        SKColor(red: red, green: green, blue: blue, alpha: alpha)
    }
}
