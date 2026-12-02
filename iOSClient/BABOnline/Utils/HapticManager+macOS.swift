#if os(macOS)
/// The macOS half of HapticManager.swift: the same static API, and nothing happens (the HIG
/// keeps trackpad haptics for drag alignment; a tick on a click feels wrong).
enum HapticManager {
    /// Light tap — card play
    static func lightImpact() {}
    /// Medium tap — bid submit
    static func mediumImpact() {}
    /// Success — trick win
    static func success() {}
    /// Warning — illegal card
    static func warning() {}
    /// Error — connection lost
    static func error() {}
    /// Selection changed
    static func selection() {}
}
#endif
