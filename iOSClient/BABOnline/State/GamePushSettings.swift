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

/// "Notify me when someone starts a game" (iOS: the Account sheet's Notifications section; Mac:
/// Settings > Table), a per-device switch kept in UserDefaults, off by default. The system's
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
/// The server answers each with `pushDevice {on, refused?}` (`acknowledged`), which is logged only.
@MainActor
final class GamePushSettings: ObservableObject {
    static let shared = GamePushSettings()

    enum Key {
        static let isOn = "newGamePushOn"
        static let token = "newGamePushToken"
    }

    /// The switch (persisted).
    @Published private(set) var isOn: Bool
    /// The permission was refused: the switch is off and the line says where to allow it.
    @Published private(set) var denied = false
    /// The permission prompt is up.
    @Published private(set) var asking = false

    /// The device's APNs token in hex (persisted, so a sign-out after a relaunch can still
    /// remove it before APNs answers again).
    private(set) var token: String?
    /// The token sent with `on: true` since the last signed-in connect.
    private var sentOn: String?
    /// The server's last answer (`pushDevice`), for logs and tests.
    private(set) var lastAck: (on: Bool, refused: String?)?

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
        if let token, sessionReady() { send(Self.payload(token: token, on: false)) }
        sentOn = nil
        denied = false
        store(on: false)
    }

    // MARK: - The session

    /// A signed-in connect: while the switch is on, register again (the token may have changed)
    /// and send the token known now; a permission withdrawn in Settings turns the switch off.
    func sessionEstablished() {
        sentOn = nil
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
        if let token, sessionReady() { send(Self.payload(token: token, on: false)) }
        denied = true
        sentOn = nil
        store(on: false)
    }

    /// Sign Out (the Account sheet, the Mac's Account pane): the token off for this account
    /// before the session ends. The switch stays on for the next account on this device.
    func signingOut() {
        if isOn, let token, sessionReady() { send(Self.payload(token: token, on: false)) }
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

    /// The server's `pushDevice {on, refused?}`.
    func acknowledged(_ dict: [String: Any]) {
        let on = dict["on"] as? Bool ?? false
        let refused = dict["refused"] as? String
        lastAck = (on, refused)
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
        print("[Push] setPushDevice on (\(Self.platform), \(Self.environment))")
        send(Self.payload(token: token, on: true))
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

/// The switch's words (iOS Account sheet, Mac Settings > Table).
enum GamePushCopy {
    static let toggle = "Notify me when someone starts a game"
    static let footer = "Sent when another player starts a game while you're not in BAB Online."
    #if os(macOS)
    static let denied = "Allow notifications for BAB Online in System Settings."
    #else
    static let denied = "Allow notifications for BAB Online in Settings."
    #endif
}
