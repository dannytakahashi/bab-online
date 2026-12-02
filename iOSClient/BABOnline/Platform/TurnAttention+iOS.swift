#if os(iOS)
import Foundation

extension TurnAttention {
    /// iOS asks for nothing: my turn has its haptic and its sound (TurnHaptic, TableSoundCues).
    static var platformOutput: Output { .none }

    static func observeActivation(_ activated: @escaping @MainActor () -> Void) {}
}
#endif
