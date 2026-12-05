#if os(macOS)
#if DEBUG
import AppKit

extension UIFixture {
    /// "fixture.sentClick" for the event being handled now (`sentClick`); the AppKit read lives
    /// here, in a whole-file macOS file (the Apple platform rule).
    static func currentSentClick() -> String { sentClick(NSApp.currentEvent) }

    /// "fixture.sentClick": the event a main-room row's send went out on, "count=<n> lag=<ms>"
    /// (a mouse event's clickCount and the milliseconds from it to the send: a Join that waited
    /// for a double-click recognizer read ~350), or "count=- lag=-" off a mouse event (Return). A
    /// menu item's action may run with the mouse-up that ended the menu's tracking as the current
    /// event, so it reads "count=- lag=-" or "count=1 lag=<n>" (the UI test's `assertMenuSend`).
    static func sentClick(_ event: NSEvent?) -> String {
        guard let event, [.leftMouseDown, .leftMouseUp].contains(event.type) else { return "count=- lag=-" }
        let lag = (ProcessInfo.processInfo.systemUptime - event.timestamp) * 1000
        return "count=\(event.clickCount) lag=\(Int(lag.rounded()))"
    }
}
#endif
#endif
