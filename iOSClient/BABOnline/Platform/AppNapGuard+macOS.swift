#if os(macOS)
import Foundation
import Combine

/// Keeps App Nap off while I am in a game lobby, a tournament lobby or at a table, or in voice:
/// an occluded window's napping process coalesces timers, which would slow the socket's ping
/// replies, the bid clock and the ack timers. The main room may nap (a wake there is checked
/// like a foreground, AppPresence+macOS).
@MainActor
final class AppNapGuard {
    static let shared = AppNapGuard()

    /// Whether `screen` (and voice) must not nap. Pure.
    nonisolated static func holdsActivity(screen: AppState.Screen, inVoice: Bool) -> Bool {
        if inVoice { return true }
        switch screen {
        case .gameLobby, .tournamentLobby, .game: return true
        case .signIn, .register, .mainRoom: return false
        }
    }

    private var activity: NSObjectProtocol?
    private var subscription: AnyCancellable?

    /// Follows the app's screen and voice from now on (the app's launch; later calls change
    /// nothing).
    func start(appState: AppState, voice: VoiceChatManager? = nil) {
        guard subscription == nil else { return }
        let voice = voice ?? .shared
        subscription = appState.$screen.combineLatest(voice.$isActive)
            .map { Self.holdsActivity(screen: $0, inVoice: $1) }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] holds in MainActor.assumeIsolated { self?.setHolding(holds) } }
    }

    /// Holds or releases the activity.
    func setHolding(_ holds: Bool) {
        if holds, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                             reason: "Seated at a BAB Online table")
        } else if !holds, let held = activity {
            ProcessInfo.processInfo.endActivity(held)
            activity = nil
        }
    }

    var isHolding: Bool { activity != nil }
}
#endif
