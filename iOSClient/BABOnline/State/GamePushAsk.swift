import Foundation
import Combine

/// The main room's one-time question about game notifications ("Get a notification when someone
/// starts a game?", `GamePushAskCard`), iOS, iPadOS and the Mac. It asks in the app's own words
/// first, so a "no" costs nothing: the system's prompt, whose "Don't Allow" can only be undone in
/// Settings, shows only after Turn On (`GamePushSettings.set(true)`, the Settings switch's path).
///
/// - Due (persisted): a game finished on this device (`gameFinished`, the results screen), or the
///   main room stayed empty with the session up for `emptyWait` (`roomStayedEmpty`, LobbyListView).
/// - Shown while due, unanswered, the switch off and the system's permission known and not denied
///   (denied, only Settings can change it: nothing to ask).
/// - Answered (persisted, this device for good): Turn On, Not Now, or the switch turned on in
///   Settings at any time. The switch stays in Settings either way.
@MainActor
final class GamePushAsk: ObservableObject {
    static let shared = GamePushAsk()

    enum Key {
        static let answered = "newGamePushAskAnswered"
        static let due = "newGamePushAskDue"
    }

    /// How long the main room has to stay empty, with the session up, before it counts: the
    /// lists arrive a moment after the room shows.
    static let emptyWait: Duration = .seconds(3)

    @Published private(set) var answered: Bool
    @Published private(set) var due: Bool
    /// The system's answer for BAB Online's notifications; nil until checked (`checkPermission`).
    @Published private(set) var permission: PushAuthorization?
    /// The switch (mirrored from `push`, so the card follows it).
    @Published private(set) var switchOn: Bool

    let push: GamePushSettings
    private let defaults: UserDefaults
    /// DEBUG fixtures: nothing is read from or kept on disk.
    private let persists: Bool
    private var watchers: [AnyCancellable] = []

    init(defaults: UserDefaults = .standard, push: GamePushSettings? = nil, fixture: GamePushAskFixture = .current) {
        self.defaults = defaults
        self.push = push ?? .shared
        switch fixture {
        case .none:
            persists = true
            answered = defaults.bool(forKey: Key.answered)
            due = defaults.bool(forKey: Key.due)
            permission = nil
        case .hidden:
            // a UI fixture that did not ask for the card: never shown, never kept
            persists = false
            answered = true
            due = false
            permission = nil
        case .shown:
            persists = false
            answered = false
            due = true
            permission = .notDetermined
        }
        // the fixture's card ignores a switch left on by an earlier run on the same device
        switchOn = fixture == .shown ? false : self.push.isOn
        guard fixture != .shown else { return }
        self.push.$isOn
            .removeDuplicates()
            .sink { [weak self] on in
                guard let self else { return }
                self.switchOn = on
                // turned on anywhere (Settings, the card): the question is answered for good
                if on { self.markAnswered() }
            }
            .store(in: &watchers)
        // the system's prompt answered from the Settings switch: read the permission again (the
        // Mac's prompt never makes the app inactive, so no become-active read follows it)
        self.push.$asking
            .removeDuplicates()
            .dropFirst()
            .filter { !$0 }
            .sink { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in await self.checkPermission() }
            }
            .store(in: &watchers)
    }

    /// The card shows (`GamePushAskRules.shows`).
    var shows: Bool {
        GamePushAskRules.shows(answered: answered, due: due, switchOn: switchOn, permission: permission)
    }

    /// The results screen showed: the next main room asks.
    func gameFinished() { markDue() }

    /// The main room stayed empty for `emptyWait` with the session up.
    func roomStayedEmpty() { markDue() }

    /// Reads the system's permission (the main room's appearance, and each return to the front).
    func checkPermission() async {
        guard persists else { return }
        permission = await push.center.authorization()
    }

    /// Turn On: the Settings switch's own path (the system's prompt, then registration).
    func turnOn() async {
        markAnswered()
        // a fixture's card never raises the system's prompt or keeps the switch
        guard persists else { return }
        await push.set(true)
    }

    /// Not Now: never asked again on this device.
    func notNow() { markAnswered() }

    private func markDue() {
        guard !due else { return }
        due = true
        if persists { defaults.set(true, forKey: Key.due) }
    }

    private func markAnswered() {
        guard !answered else { return }
        answered = true
        if persists { defaults.set(true, forKey: Key.answered) }
    }
}

/// When the card shows: due, unanswered, the switch off, and the permission known and not denied.
enum GamePushAskRules {
    static func shows(answered: Bool, due: Bool, switchOn: Bool, permission: PushAuthorization?) -> Bool {
        guard due, !answered, !switchOn, let permission else { return false }
        return permission != .denied
    }
}

/// Test launches and the card: `-uiGamePushAsk YES` shows it in a fixture; any other fixture, and
/// a DEBUG `-serverURL` launch (the Live UI tests, agent runs), never shows it, so no screen's
/// layout changes under a test and nothing is kept on the test device; otherwise `.none`.
enum GamePushAskFixture {
    case none, hidden, shown

    static var current: GamePushAskFixture {
        #if DEBUG
        let defaults = UserDefaults.standard
        let asked = defaults.bool(forKey: "uiGamePushAsk")
        if UIFixture.isActive { return asked ? .shown : .hidden }
        if defaults.string(forKey: "serverURL") != nil, !asked { return .hidden }
        return .none
        #else
        return .none
        #endif
    }
}

/// The card's words (the same on every client; the Mac's say nothing about tapping).
enum GamePushAskCopy {
    static let title = "Get a notification when someone starts a game?"
    static let detail = "Only while you're not in BAB Online. You can change this in Settings."
    static let turnOn = "Turn On"
    static let notNow = "Not Now"
    /// The title and the line read as one element (a combined group reads empty on the Mac).
    static var spoken: String { "\(title) \(detail)" }
}
