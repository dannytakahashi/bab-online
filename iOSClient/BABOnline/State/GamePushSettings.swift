import Foundation
import Combine

/// The system side of game notifications (`SystemPushCenter`, Platform/PushCenter*.swift; tests
/// use a fake).
@MainActor
protocol PushCenter: AnyObject {
    /// What the person answered for BAB Online's notifications.
    func authorization() async -> PushAuthorization
    /// Asks for alerts and sounds (the system asks once; later calls answer at once).
    func requestAuthorization() async -> Bool
    /// Asks APNs for this device's token; the app delegate hands it to `GamePushSettings.registered`.
    func registerForRemoteNotifications()
}

enum PushAuthorization: Equatable { case notDetermined, denied, authorized }

/// "Notify me when someone starts a game" (iOS: the Settings sheet's device group; Mac:
/// Settings > Notifications), a per-device switch kept in UserDefaults, off by default. The system's
/// permission is asked only when it is turned on.
///
/// - On: permission (alerts, sounds); granted, the device registers with APNs and its token goes
///   to the server as `setPushDevice {platform, token, environment, on: true}`; refused, the switch
///   goes back off and `denied` shows where to allow it.
/// - While on: every signed-in connect (`sessionEstablished`) registers again and sends the token
///   again (tokens change); a permission withdrawn in Settings since turns the switch off.
/// - Off, a sign-out (`signingOut`): `on: false` for the token first, while the socket is still
///   signed in, so the server forgets the device for that account. Another account signing in on
///   this device sends `on: true`, which moves the token to it.
/// - Every `on: false` is kept as owed (`Key.pendingOff`) until the server answers it: one that
///   could not go (the socket was reconnecting, a sign-out then, a server sign-out
///   `signedOutByServer`) goes at the next signed-in connect, before anything else. The server
///   removes a token only for the account that holds it, so another account's connect changes
///   nothing; one that turns the switch on for the same token needs none (`on: true` keeps it).
/// The server answers each with `pushDevice {on, refused?}` (`acknowledged`): a plain `on: false`
/// settles what was owed.
@MainActor
final class GamePushSettings: ObservableObject {
    static let shared = GamePushSettings()

    enum Key {
        static let isOn = "newGamePushOn"
        static let token = "newGamePushToken"
        /// A token whose `on: false` the server has not answered yet.
        static let pendingOff = "newGamePushPendingOff"
    }

    /// The switch (persisted).
    @Published private(set) var isOn: Bool
    /// The permission was refused: the switch is off and the line says where to allow it.
    @Published private(set) var denied = false
    /// The permission prompt is up.
    @Published private(set) var asking = false

    /// What the switch shows: on while the permission prompt is up too, so it does not snap back
    /// off under the system's alert (refused, it goes off with the line).
    var showsOn: Bool { isOn || asking }

    /// The device's APNs token in hex (persisted, so a sign-out after a relaunch can still
    /// remove it before APNs answers again).
    private(set) var token: String?
    /// The token sent with `on: true` since the last signed-in connect.
    private var sentOn: String?
    /// The server's last answer (`pushDevice`), for logs and tests.
    private(set) var lastAck: (on: Bool, refused: String?)?
    /// A token whose `on: false` is owed (persisted): sent at the next signed-in connect.
    var pendingOff: String? { defaults.string(forKey: Key.pendingOff) }

    var center: PushCenter
    /// Sends setPushDevice (`SocketService.emit`).
    var send: ([String: Any]) -> Void = { SocketService.shared.emit(SocketEvents.Client.setPushDevice, $0) }
    /// The socket is signed in (`SocketService.isSessionReady`): only then does the server take it.
    var sessionReady: () -> Bool = { SocketService.shared.isSessionReady }

    private let defaults: UserDefaults
    private var watchers: [AnyCancellable] = []

    init(defaults: UserDefaults = .standard, center: PushCenter? = nil) {
        self.defaults = defaults
        self.center = center ?? SystemPushCenter.shared
        isOn = defaults.bool(forKey: Key.isOn)
        token = defaults.string(forKey: Key.token)
    }

    /// `ios` or `macos` (contract c2s setPushDevice).
    static var platform: String {
        #if os(macOS)
        return "macos"
        #else
        return "ios"
        #endif
    }

    /// The APNs environment the build's token belongs to: Debug builds `sandbox`, Release
    /// `production`.
    static var environment: String {
        #if DEBUG
        return "sandbox"
        #else
        return "production"
        #endif
    }

    /// The setPushDevice payload.
    static func payload(token: String, on: Bool) -> [String: Any] {
        ["platform": platform, "token": token, "environment": environment, "on": on]
    }

    /// An APNs token's bytes as the lowercase hex the server takes.
    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    /// Wires the shared instance to the socket (AppGraph.setupSocket): every signed-in connect.
    func attach(socket: SocketService) {
        watchers = [socket.$isSessionReady.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] ready in if ready { self?.sessionEstablished() } }]
    }

    // MARK: - The switch

    /// The switch turned on (asks first) or off.
    func set(_ on: Bool) async {
        if on { await turnOn() } else { turnOff() }
    }

    func turnOn() async {
        guard !isOn, !asking else { return }
        asking = true
        let granted = await center.requestAuthorization()
        asking = false
        guard granted else {
            denied = true
            store(on: false)
            print("[Push] Notifications refused: the switch stays off")
            return
        }
        denied = false
        store(on: true)
        sentOn = nil
        register()
    }

    func turnOff() {
        if let token { sendOff(token) }
        sentOn = nil
        denied = false
        store(on: false)
    }

    // MARK: - The session

    /// A signed-in connect: while the switch is on, register again (the token may have changed)
    /// and send the token known now; a permission withdrawn in Settings turns the switch off.
    func sessionEstablished() {
        sentOn = nil
        sendPendingOff()
        guard isOn else { return }
        Task { @MainActor in await refreshForSession() }
    }

    /// `sessionEstablished`'s work (tests await it).
    func refreshForSession() async {
        guard isOn else { return }
        await recheckPermission()
        guard isOn else {
            print("[Push] Notifications withdrawn in Settings: the switch is off")
            return
        }
        sendOnIfReady()
        register()
    }

    /// The Settings screen appeared or the app came back to the front: a permission withdrawn in
    /// Settings since turns the switch off, with the line that says where to allow it.
    /// A refusal since allowed in Settings clears the line (the switch stays off until turned on).
    func recheckPermission() async {
        let status = await center.authorization()
        if status != .denied { denied = false }
        guard isOn, status == .denied else { return }
        if let token { sendOff(token) }
        denied = true
        sentOn = nil
        store(on: false)
    }

    /// Sign Out (the Settings sheet, the Mac's Account pane): the token off for this account
    /// before the session ends (owed, if the socket is reconnecting), or an off still owed from
    /// a switch turned off while it was. The switch stays on for the next account on this device.
    func signingOut() {
        if isOn, let token { sendOff(token) } else { sendPendingOff() }
        sentOn = nil
    }

    /// The server signed this device out (`forceLogout`: a revoked session, a password reset,
    /// sign out everywhere): the socket can no longer send, so `on: false` is owed to the next
    /// signed-in connect (it removes the row only if that is the same account).
    func signedOutByServer() {
        if isOn, let token { owe(token) }
        sentOn = nil
    }

    // MARK: - APNs

    /// The app delegate's `didRegisterForRemoteNotificationsWithDeviceToken`.
    func registered(token data: Data) {
        registered(hexToken: Self.hex(data))
    }

    func registered(hexToken: String) {
        guard !hexToken.isEmpty else { return }
        if token != hexToken {
            token = hexToken
            defaults.set(hexToken, forKey: Key.token)
        }
        sendOnIfReady()
    }

    /// The app delegate's `didFailToRegisterForRemoteNotificationsWithError` (a simulator without
    /// APNs; DEBUG builds then use `-fakePushToken`).
    func registrationFailed(_ error: Error) {
        print("[Push] APNs registration failed: \(error.localizedDescription)")
        #if DEBUG
        useFakeToken()
        #endif
    }

    /// The server's `pushDevice {on, refused?}`. A plain `on: false` (the row is gone, or was
    /// never this account's) settles an owed off; a refusal ('Sign in first', 'Try again later')
    /// keeps it owed.
    func acknowledged(_ dict: [String: Any]) {
        let on = dict["on"] as? Bool ?? false
        let refused = dict["refused"] as? String
        lastAck = (on, refused)
        if !on, refused == nil, pendingOff != nil { defaults.removeObject(forKey: Key.pendingOff) }
        print("[Push] pushDevice on: \(on)\(refused.map { ", refused: \($0)" } ?? "")")
    }

    private func register() {
        center.registerForRemoteNotifications()
        #if DEBUG
        // live checks: a simulator that gives no token in time registers the fake one
        if Self.fakeToken != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.fakeTokenWait) { [weak self] in
                guard let self, self.isOn, self.sentOn == nil else { return }
                self.useFakeToken()
            }
        }
        #endif
    }

    private func sendOnIfReady() {
        guard isOn, let token, sessionReady(), sentOn != token else { return }
        sentOn = token
        // on: true keeps the token for this account: an off owed for it is moot
        if pendingOff == token { defaults.removeObject(forKey: Key.pendingOff) }
        print("[Push] setPushDevice on (\(Self.platform), \(Self.environment))")
        send(Self.payload(token: token, on: true))
    }

    /// `on: false` for `token`: owed until the server answers, sent now if the socket is signed in.
    private func sendOff(_ token: String) {
        owe(token)
        guard sessionReady() else {
            print("[Push] setPushDevice off owed: sent at the next signed-in connect")
            return
        }
        send(Self.payload(token: token, on: false))
    }

    private func owe(_ token: String) {
        defaults.set(token, forKey: Key.pendingOff)
    }

    /// A signed-in connect: the owed off first, unless the switch is on for that same token
    /// (the `on: true` that follows keeps it for this account; sent both, the server could run
    /// them out of order).
    private func sendPendingOff() {
        guard let owed = pendingOff, sessionReady() else { return }
        if isOn, owed == token { return }
        print("[Push] setPushDevice off (owed)")
        send(Self.payload(token: owed, on: false))
    }

    private func store(on: Bool) {
        isOn = on
        defaults.set(on, forKey: Key.isOn)
    }

    #if DEBUG
    /// `-fakePushToken <hex>` (DEBUG only): the token used when the simulator gives none, so live
    /// checks can register a device. Never in Release.
    static var fakeToken: String? {
        guard let t = UserDefaults.standard.string(forKey: "fakePushToken"), !t.isEmpty,
              t.allSatisfy(\.isHexDigit) else { return nil }
        return t.lowercased()
    }
    static var fakeTokenWait: TimeInterval = 3

    private func useFakeToken() {
        guard let fake = Self.fakeToken else { return }
        print("[Push] Using -fakePushToken")
        registered(hexToken: fake)
    }
    #endif
}

/// The switch's words (the iOS Settings sheet's device group, the Mac's Settings > Notifications).
enum GamePushCopy {
    static let toggle = "Notify me when someone starts a game"
    /// The switch's second line in the iOS sheet (its group has one footer for every row).
    static let when = "While you're not in BAB Online"
    static let footer = "Sent when another player starts a game while you're not in BAB Online."
    #if os(iOS)
    /// The refusal's line under the iOS switch (the Mac's pane has one line for both of its
    /// notification switches, NotificationSettingsCopy.denied).
    static let denied = "Allow notifications for BAB Online in Settings."
    #endif
}
