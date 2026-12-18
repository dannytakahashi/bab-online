import Foundation
import Combine

/// The Mac's Settings window's own preferences (Mac PR4, plan §3.7 / §3.8), each one a
/// UserDefaults key read where it acts:
/// - `playsSoundsWhenInactive` (default on): table sounds and the bid clock's tune while another
///   app is in front (AppPresence+macOS's `mayPlaySound`, MacSoundPolicy);
/// - `bouncesOnTurn` (default on): the Dock icon bounces once when the game needs me (my turn,
///   my draw at a game's start, my tournament table, my Cut for a buck draw) while the app is
///   not active (TurnAttention; "Bounce the Dock icon when the game needs me");
/// - `notifiesOnTurn` (default off): a notification then ("Your turn to bid", "Draw a card: your
///   game is starting", ...), and "A bot is playing for you." when a bot takes my seat; turning
///   it on asks for the system's permission (the Notifications pane, "Notify me when the game needs me");
/// - `hoverLifts` (default on): the pointer's hover raises a playable card (HandNode's
///   `hoverLiftKey`);
/// - `activationPolicy`: HandNode's stored `cardActivation` preference ("Click to play" /
///   "Click to lift, click again to play"), its platform default while unset.
///
/// Pure Foundation, so it compiles on iOS too, where nothing reads it: TurnAttention asks for
/// nothing there (`TurnAttention.platformOutput` is `.none`), sound follows the scene's phase,
/// and there is no hover.
@MainActor
final class MacSettings: ObservableObject {
    static let shared = MacSettings()

    enum Key {
        static let playsSoundsWhenInactive = "macPlaysSoundsWhenInactive"
        static let bouncesOnTurn = "macBouncesOnTurn"
        static let notifiesOnTurn = "macNotifiesOnTurn"
        static let hoverLifts = HandNode.hoverLiftKey
        static let activationPolicy = HandNode.ActivationPolicy.defaultsKey
    }

    @Published var playsSoundsWhenInactive: Bool {
        didSet { defaults.set(playsSoundsWhenInactive, forKey: Key.playsSoundsWhenInactive) }
    }
    @Published var bouncesOnTurn: Bool {
        didSet { defaults.set(bouncesOnTurn, forKey: Key.bouncesOnTurn) }
    }
    @Published var notifiesOnTurn: Bool {
        didSet { defaults.set(notifiesOnTurn, forKey: Key.notifiesOnTurn) }
    }
    @Published var hoverLifts: Bool {
        didSet { defaults.set(hoverLifts, forKey: Key.hoverLifts) }
    }
    @Published var activationPolicy: HandNode.ActivationPolicy {
        didSet { defaults.set(activationPolicy.rawValue, forKey: Key.activationPolicy) }
    }

    /// What the attention on my turn should do (TurnAttentionPolicy's input).
    var turnAttention: TurnAttentionPolicy.Settings {
        TurnAttentionPolicy.Settings(bounces: bouncesOnTurn, notifies: notifiesOnTurn)
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        playsSoundsWhenInactive = defaults.object(forKey: Key.playsSoundsWhenInactive) as? Bool ?? true
        bouncesOnTurn = defaults.object(forKey: Key.bouncesOnTurn) as? Bool ?? true
        notifiesOnTurn = defaults.object(forKey: Key.notifiesOnTurn) as? Bool ?? false
        hoverLifts = HandNode.storedHoverLifts(in: defaults)
        activationPolicy = HandNode.ActivationPolicy.stored(in: defaults)
    }

    /// "Notify me when the game needs me" turned on: the system's permission is asked (`authorize`:
    /// UNUserNotificationCenter's prompt, or its earlier answer). Refused, the switch goes back
    /// off and the answer is false (the Notifications pane says where to allow it).
    @discardableResult
    func enableTurnNotifications(authorize: @MainActor () async -> Bool) async -> Bool {
        let granted = await authorize()
        notifiesOnTurn = granted
        return granted
    }
}
