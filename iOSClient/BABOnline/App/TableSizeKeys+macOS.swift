#if os(macOS)
import AppKit

/// Cmd-= for View > Larger Table. The menu item's key is "+" (shown as Cmd-+, as in every Mac
/// app's zoom), and AppKit matches it only to the character typed: on a US layout that is
/// Shift-Cmd-=, and a plain Cmd-= (what people press) found no item (checked against a real
/// NSMenu: Cmd-= false, Shift-Cmd-= true). The apps that take both carry a hidden second item;
/// SwiftUI's Commands cannot hide one, so an app-wide local monitor maps a plain Cmd-= to the
/// same store call, under the same predicate as the item (`TableZoomCeiling.canEnlarge`).
@MainActor
enum TableSizeKeys {
    private static var monitor: Any?

    /// From the main window's first appearance (BABOnlineApp); later calls change nothing.
    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let used = MainActor.assumeIsolated { handle(event) }
            return used ? nil : event
        }
    }

    /// The event is a plain Cmd-= (any layout that types "=" without Shift).
    nonisolated static func isLargerAlias(characters: String?, flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function]) == .command
            && characters == "="
    }

    /// Larger Table for a plain Cmd-=, when Larger can change something: true when used.
    static func handle(_ event: NSEvent) -> Bool { handle(event, store: .shared) }

    static func handle(_ event: NSEvent, store: TableZoomCeilingStore) -> Bool {
        guard isLargerAlias(characters: event.charactersIgnoringModifiers, flags: event.modifierFlags),
              store.ceiling.canEnlarge else { return false }
        store.larger()
        return true
    }
}
#endif
