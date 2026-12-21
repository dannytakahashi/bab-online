import CoreGraphics

/// Which windows get the app's own column of controls (SideColumn+iOS.swift; pure).
enum SideColumnRules {
    /// The Duo's vertical bar's width (its trailing safe-area inset).
    static let width: CGFloat = 84
    /// The docked game log (GameContainerView's side panel) and the narrowest table beside it.
    static let log: CGFloat = 320
    static let table: CGFloat = 560

    /// An iPad window in the open Duo's landscape shape: wider than tall, with room for the table,
    /// the docked log and the column. Portrait and small Split View or Stage Manager windows never.
    static func fits(_ window: CGSize, device: DeviceClass) -> Bool {
        device == .pad && window.width > window.height && window.width >= table + log + width
    }

    /// The last answer for this app's window (SideColumnReader).
    @MainActor static var last = false
}
