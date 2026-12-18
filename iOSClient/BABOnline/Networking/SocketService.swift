import Foundation
import SwiftUI
import SocketIO
import Combine

/// A user-facing failure the server sent as an 'error' event ({ type?, message }).
/// Each one gets its own id so repeating the same message re-shows the toast.
/// A button on a toast (ServerErrorToast): "Watch" on "That game has already started.". Equal by
/// its words and id (the closure is not compared).
struct NoticeAction: Equatable {
    let title: String
    let identifier: String
    let run: @MainActor () -> Void

    static func == (a: NoticeAction, b: NoticeAction) -> Bool { a.title == b.title && a.identifier == b.identifier }
}

struct ServerErrorNotice: Equatable {
    /// `.info`: a neutral notice through the same toast (a new tournament host, a cancelled
    /// tournament: the web's showInfo), not a failure.
    enum Kind: Equatable { case error, info }

    let id = UUID()
    let message: String
    var kind: Kind = .error
    /// VoiceOver says it at high priority (the play-again "Back in" line, posted as its screen
    /// changes: the new screen's own speech would cut a default one off).
    var urgent = false
    /// VoiceOver hears it this long after it is posted (0: at once): a notice posted in the same
    /// tick as a screen change (forceLogout's sign-in, abortGame's main room) waits for the new
    /// screen, as the play-again line does (LobbyReturn.announceDelay), so the screen's own
    /// speech does not cut it off.
    var announceDelay: TimeInterval = 0
    /// Drawn as a toast (ServerErrorToast). False: VoiceOver still hears it, but the screen shows
    /// it itself (the Mac lobby's play-again line is a row of its form, never a toast over its
    /// Players header: LobbyReturn.backInNotice).
    var drawsToast = true
    /// A button beside the words (the toast then stays up `ServerErrorToast.actionSeconds`).
    var action: NoticeAction?
    /// The wait for a notice posted with a screen change (ContentView animates it over 0.3 s).
    static let screenChangeDelay: TimeInterval = 0.6
    /// When it was posted: a toast layer mounted just after (the sign-in's, after forceLogout)
    /// still shows a notice this recent (ServerErrorToast.fresh).
    let at = Date()

    /// What VoiceOver hears for a new notice (every toast: server refusals, restore, tournament,
    /// voice, admin and table notices), posted once per notice by SocketService.serverError.
    static var announce: (ServerErrorNotice) -> Void = { notice in
        var text = AttributedString(notice.message)
        if notice.urgent { text.accessibilitySpeechAnnouncementPriority = .high }
        let said = text
        if notice.announceDelay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + notice.announceDelay) {
                AccessibilityNotification.Announcement(said).post()
            }
        } else {
            AccessibilityNotification.Announcement(said).post()
        }
    }
}

/// The server sends one failure twice while V1_REMOVALS #1 is in phase A: the
/// app-level `error` ({type?, message, handler?}; Socket.IO-Client-Swift
/// delivers it as `clientEvent: .error`) and `serverError` ({code, message,
/// handler}). Phase B drops `error`. Whichever arrives first is shown (toast,
/// table resync); the other copy, the same message and handler from the
/// other channel within `window`, is dropped. The same message again on the
/// same channel is a new failure (a repeated tap) and is shown again.
struct ServerErrorDeduper {
    enum Channel: Equatable { case error, serverError }
    static let window: TimeInterval = 1.5

    private var last: (channel: Channel, message: String, handler: String?, at: Date)?

    /// true: handle this one; false: the other channel's copy of the failure just handled
    /// (same handler; with no handler, the same message: the two may word it differently).
    mutating func accept(_ channel: Channel, message: String, handler: String?, at now: Date = Date()) -> Bool {
        if let l = last, l.channel != channel, now.timeIntervalSince(l.at) < Self.window,
           l.handler == handler, handler != nil || l.message == message {
            last = nil  // one twin per failure: a third copy is a new one
            return false
        }
        last = (channel, message, handler, now)
        return true
    }
}

/// Singleton managing the Socket.IO connection.
final class SocketService: ObservableObject {
    static let shared = SocketService()

    @Published var isConnected = false
    /// Signed in on the current server-side socket (sign-in, sign-up or the restore answered):
    /// false from every new `.connect` until then. Main-room actions wait for it
    /// (`noteSessionEstablished`).
    @Published var isSessionReady = false
    /// A foreground probe is in flight (`resumeAfterKeepAlive`): the socket may still be
    /// replaced, and an action sent on it now would be lost with it. Main-room actions wait
    /// (`canSendMainRoomActions`); nothing else shows it (no toast: a live link answers in
    /// milliseconds). Cleared when the probe ends: kept, or rebuilt (the session gate,
    /// `isSessionReady` false, takes over).
    @Published private(set) var isForegroundProbing = false
    /// New Game, Tournament, Join and Spectate: signed in on this socket, and the socket is
    /// not about to be replaced by a foreground probe.
    var canSendMainRoomActions: Bool { isSessionReady && !isForegroundProbing }

    /// The table part of the server's 'error' (also driven by the replay tests):
    /// a refused play/bid/resync makes the table resync instead of waiting (21.10).
    @MainActor
    static func routeTableError(_ dict: [String: Any], to store: GameState) {
        if let handler = dict["handler"] as? String, ["playCard", "playerBid", "requestSnapshot"].contains(handler) {
            store.apply(.local(.transportError(handler: handler)))
        }
        // "Take back control" waiting: the paused table's hold keeps it waiting to the resume
        // (TakeBackRules.holds); a refused /active ends the wait (TakeBackRules.endsWait)
        if store.state.table.takeBackSent {
            let handler = dict["handler"] as? String, message = dict["message"] as? String
            if TakeBackRules.holds(handler: handler, message: message) {
                store.apply(.local(.takeBackHeld))
            } else if TakeBackRules.endsWait(handler: handler, message: message) {
                store.apply(.local(.chatRefused))
            }
        }
    }
    /// The table store (set by BABOnlineApp) for transport errors of game actions.
    weak var gameState: GameState?
    @Published var connectionError: String?
    /// The one toast slot (ServerErrorToast): a server refusal, or a neutral `.info` notice
    /// (a new tournament host, a cancelled tournament). The latest one replaces the one showing.
    @Published var serverError: ServerErrorNotice? {
        // VoiceOver hears every new toast once (toast audit 2026-11-18: only table notices were
        // announced; a toast is no focus target, so the rest went unheard)
        didSet { if let n = serverError, n.id != oldValue?.id { ServerErrorNotice.announce(n) } }
    }

    /// The background keep-alive (iOS: a background task).
    private let keepAlive: KeepAlive = PlatformKeepAlive()
    var isBackgroundTaskActive: Bool { keepAlive.isActive }

    private(set) var manager: SocketManager?
    private(set) var socket: SocketIOClient?
    var eventRouter: SocketEventRouter?

    /// Set by BABOnlineApp so SocketService can auto-restore session on reconnect
    weak var authState: AuthState?

    /// The server URL — simulator uses localhost, physical device uses production (ServerConfig)
    private var serverURL: String { serverURLOverride ?? ServerConfig.baseURL }
    /// Tests only: where `connect` goes instead (ForegroundReconnectTests: a refused local port).
    var serverURLOverride: String?
    /// `serverError` (V1_REMOVALS #1 phase A/B; its constant joins SocketEvents.swift with the contract entry).
    static let serverErrorEvent = "serverError"
    private var errorDeduper = ServerErrorDeduper()

    var socketId: String? { socket?.sid }

    private init() {
        // Error reports go out on the current socket, only while it is connected (else they wait for flush)
        ErrorReporter.shared.sender = { [weak self] payload in
            guard let socket = self?.socket, socket.status == .connected else { return false }
            socket.emit(SocketEvents.Client.clientError, payload)
            return true
        }
    }

    // MARK: - Connection

    /// Debug fixture mode (`-uiFixture`, item 26) never opens a socket, on any
    /// path (launch, foreground, settings): every connect funnels through here.
    static var connectionsDisabled: Bool {
        #if DEBUG
        return UIFixture.isActive
        #else
        return false
        #endif
    }

    func connect() {
        if Self.connectionsDisabled { return }
        // If socket already exists, just reconnect it (preserves registered handlers)
        if let socket = socket {
            if socket.status != .connected {
                socket.connect()
            }
            return
        }
        openConnection()
    }

    /// A new manager and default socket for `url` (not connected yet).
    static func makeConnection(url: URL) -> (SocketManager, SocketIOClient) {
        var config: SocketIOClientConfiguration = [
            .compress,
            .reconnects(true),
            .reconnectAttempts(-1),
            .reconnectWait(1),
            .reconnectWaitMax(5),
            .forceWebsockets(false),
        ]
        #if DEBUG
        // Transport logging is opt-in (`-socketLog YES`), and even then payloads that carry
        // credentials are redacted (RedactingSocketLogger). Release builds never log payloads.
        if RedactingSocketLogger.isEnabled {
            config.insert(.logger(RedactingSocketLogger()))
        }
        #endif
        let manager = SocketManager(socketURL: url, config: config)
        return (manager, manager.defaultSocket)
    }

    /// Builds the manager and socket, registers every handler on the socket (this service's,
    /// then the router's, which reach it through `on`), and connects it.
    private func openConnection() {
        let (manager, socket) = Self.makeConnection(url: URL(string: serverURL)!)
        self.manager = manager
        self.socket = socket
        connectionsOpened += 1
        print("[Socket] New connection #\(connectionsOpened)")
        registerHandlers()
        eventRouter?.registerAll()
        socket.connect()
    }

    private func registerHandlers() {
        socket?.on(clientEvent: .connect) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.isConnected = true
                // a new server-side socket: nobody is signed in on it until the restore answers
                self?.isSessionReady = false
                self?.connectionError = nil
                RestartNotices.shared.reconnected()
                print("[Socket] Connected: \(self?.socket?.sid ?? "?")")
            }
            // Capabilities first (every connect, a new socket each time): the restore's replies
            // and every later payload already use the avatarUrl shapes
            self?.socket?.emit(SocketEvents.Client.clientHello, ClientHello.payload())
            // Auto-restore session on any connection (handles force-reconnect,
            // auto-reconnect, and app relaunch with stored credentials)
            if let authState = self?.authState, authState.hasStoredSession {
                print("[Socket] Auto-restoring session for: \(authState.username)")
                AuthEmitter.restoreSession(username: authState.username, sessionToken: authState.sessionToken)
                // the session gate opens only on its answer: wait for it, bounded (restoreSent)
                if let socket = self?.socket {
                    DispatchQueue.main.async { self?.restoreSent(on: socket) }
                }
            }
            // error reports made while disconnected, once the restore has had time to answer
            // (so the server can name the signed-in user); new ones wait with them until then
            ErrorReporter.shared.connected()
            DispatchQueue.main.asyncAfter(deadline: .now() + ErrorReporter.flushDelay) { ErrorReporter.shared.flush() }
        }

        socket?.on(clientEvent: .disconnect) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.isConnected = false
                self?.isSessionReady = false
                RestartNotices.shared.disconnected()
                print("[Socket] Disconnected")
            }
        }

        // The library reconnecting a socket it had connected (a dead engine found after a
        // long background, a deploy, forceReconnect) sends no .disconnect, only this status:
        // until the next .connect the socket cannot emit, so it is not connected.
        socket?.on(clientEvent: .statusChange) { [weak self] data, _ in
            guard let status = data.first as? SocketIOStatus else { return }
            DispatchQueue.main.async { self?.noteStatus(status) }
        }

        // Fires for the server's app-level 'error' event (an object with `message`:
        // lobby full, not ready, rate limit, ...) and for client transport errors (a String).
        socket?.on(clientEvent: .error) { [weak self] data, _ in
            DispatchQueue.main.async {
                if let dict = data.first as? [String: Any] {
                    self?.handleServerError(dict, channel: .error)
                } else {
                    let msg = (data.first as? String) ?? "Unknown error"
                    self?.connectionError = msg
                    print("[Socket] Error: \(msg)")
                    if !ErrorReporter.isExpectedSocketError(msg) { ErrorReporter.shared.report(kind: "socket", message: msg) }
                }
            }
        }

        // The same failures as {code, message, handler} (V1_REMOVALS #1): the only one after phase B
        socket?.on(Self.serverErrorEvent) { [weak self] data, _ in
            guard let dict = data.first as? [String: Any] else { return }
            DispatchQueue.main.async { self?.handleServerError(dict, channel: .serverError) }
        }

        // A server that closes the connection (a deploy) leaves Socket.IO-Client-Swift reconnecting
        // without a .disconnect event (statusChange clears isConnected): the restart toast learns it here
        socket?.on(clientEvent: .reconnectAttempt) { _, _ in
            DispatchQueue.main.async { RestartNotices.shared.disconnected() }
        }

        // ~1 s before every deploy closes the sockets (roadmap #17): the toast, and what will be lost
        socket?.on(SocketEvents.Server.serverShutdown) { [weak self] data, _ in
            let dict = data.first as? [String: Any]
            DispatchQueue.main.async { self?.handleServerShutdown(dict) }
        }
    }

    /// A server-side failure from either channel: one toast and one table resync per failure.
    @MainActor
    func handleServerError(_ dict: [String: Any], channel: ServerErrorDeduper.Channel, at now: Date = Date()) {
        let msg = dict["message"] as? String ?? "Something went wrong"
        guard errorDeduper.accept(channel, message: msg, handler: dict["handler"] as? String, at: now) else { return }
        // a refusal its screen answers itself, with its own words (the lobby re-entry)
        // a refused join from a tapped game notification: its own words (NewGameTaps)
        if claimNewGameJoinError?(dict) == true { return }
        if claimServerError?(dict) == true || claimTournamentServerError?(dict) == true || claimProfileServerError?(dict) == true { return }
        // the admin request limit: the open panel says it (AdminApi fails what waits)
        if claimAdminServerError?(dict) == true { return }
        // the player's words and look (NoticeText.serverError: never Joi's text; the web's)
        serverError = NoticeText.serverError(dict)
        print("[Socket] Server error: \(msg)")
        if let store = gameState { Self.routeTableError(dict, to: store) }
    }

    /// Set by LobbySocketHandler: true when it took the failure (the refused lobby re-entry
    /// after a restore, `handleRejoinRefused`), so no raw toast shows for it.
    var claimServerError: (@MainActor ([String: Any]) -> Bool)?
    /// The same for TournamentSocketHandler (the refused tournament re-entry, `handleRejoinRefused`).
    var claimTournamentServerError: (@MainActor ([String: Any]) -> Bool)?
    /// Set by NewGameTaps: true when it took the refusal of the join a tapped newGame
    /// notification sent ("That game isn't open anymore.").
    var claimNewGameJoinError: (@MainActor ([String: Any]) -> Bool)?
    /// The same for ProfileSocketHandler (a rate-limited getProfile / getPlayerProfile: its sheet says so).
    var claimProfileServerError: (@MainActor ([String: Any]) -> Bool)?

    /// Set by AdminState: true when the failure is the adminRequest rate limit and a request
    /// is waiting for its answer (`AdminApi.handleServerError`).
    var claimAdminServerError: (@MainActor ([String: Any]) -> Bool)?

    /// What a restart would cost the player now (set by BABOnlineApp: screen, table role, tournament).
    var restartPlace: (@MainActor () -> RestartNotice.Place?)?

    /// `serverShutdown {message}` (contract s2c serverShutdown; server/utils/shutdown.js): the
    /// ConnectionStatusToast shows "Restarting for an update…" until the socket is back, and
    /// the notice remembers what the player was in, for the one message after the restore.
    @MainActor
    func handleServerShutdown(_ dict: [String: Any]?, now: Date = Date()) {
        let place = restartPlace?()
        print("[Socket] Server restarting (\(place?.rawValue ?? "nothing to lose"))")
        RestartNotices.shared.serverShutdown(place: place, now: now)
    }

    /// Force a reconnect cycle (foreground after the keep-alive expired, or within it while
    /// not connected; sign-out). iOS can silently kill the WebSocket when backgrounded without
    /// firing a disconnect event, leaving the socket looking connected. The new connection
    /// makes Socket.IO fire `.connect`, and the `restoreSession` flow runs.
    ///
    /// Always a NEW manager and socket, never the old one reconnected
    /// (Socket.IO-Client-Swift 16.1.1):
    /// - Once the library is reconnecting, `_tryReconnect` schedules its next attempt after
    ///   every connect (1.5^n s with jitter, at most `reconnectWaitMax`, 5 s) whether or not
    ///   that handshake has answered, and nothing can fire or cancel the tick. Between two
    ///   attempts (manager `.notConnected`, socket `.connecting`) nothing is in flight, and
    ///   waiting for the tick left the buttons dead for up to 5 s after a deploy or a network
    ///   drop.
    /// - Each tick's `connect()` starts a new handshake on the same engine beside one still in
    ///   flight (a slow link: a polling handshake over ~1.5 s), without cancelling it, and the
    ///   late answer to the old one can be taken for the new one, losing the namespace connect
    ///   (no `.connect`, no restore) until the server drops the engine (connectTimeout, 10 s).
    ///   Read from the library source; a 2.5 s server-side handshake delay did not stall.
    ///   `SocketManager.reconnect()` runs through the same ticks, and so did the namespace
    ///   leave + join before 2026-11-12.
    /// A new manager starts exactly one handshake at once (attempt 0: no tick is scheduled
    /// until that handshake fails). The old manager is retired so that nothing of it can act
    /// later (`retire`).
    func forceReconnect() {
        if Self.connectionsDisabled { return }
        cancelForegroundProbe()
        guard let manager, let socket else {
            print("[Socket] No socket to force-reconnect, calling connect()")
            connect()
            return
        }
        print("[Socket] Force reconnect: new connection (was manager \(manager.status), socket \(socket.status))")
        Self.retire(manager: manager, socket: socket)
        self.manager = nil
        self.socket = nil
        restoreWait = nil
        isConnected = false
        isSessionReady = false
        DispatchQueue.main.async { RestartNotices.shared.disconnected() }  // as the old .disconnect would have
        openConnection()
    }

    /// The server signed this socket out (forceLogout) and leaves its namespace
    /// (`socket.disconnect()`): the engine stays open, so the library never reconnects, and the
    /// sign-in said "Connecting to server..." and took no sign-in until the app went to the
    /// background and back (live review of PR #485). A new connection, as Sign Out makes one:
    /// the credentials are cleared first, so it restores nothing. None where there is no socket.
    /// (An account deletion closes the engine, `disconnect(true)`: the library reconnects.)
    func reopenAfterServerSignOut() {
        guard manager != nil, socket != nil else { return }
        forceReconnect()
    }

    /// Makes a replaced manager and socket inert: no handler of ours runs on the old socket
    /// again, the manager never reconnects (its pending backoff tick returns at once:
    /// `_tryReconnect` needs `reconnects` and a status other than `.disconnected`), and a late
    /// answer to its handshake joins no namespace (the socket is no longer its). The engine
    /// closes; the server drops a namespace-less engine after connectTimeout.
    static func retire(manager: SocketManager, socket: SocketIOClient) {
        socket.removeAllHandlers()
        manager.reconnects = false
        manager.disconnect()
        manager.removeSocket(socket)
    }

    // MARK: - Foreground after the keep-alive

    /// What a foreground after the keep-alive does with the connection it finds
    /// (`foregroundCheck`). Until 2026-11-14 it always rebuilt: a connection that had
    /// already recovered (reconnected and restored in the background) was replaced anyway,
    /// about 2 s of reconnect and restore for nothing.
    enum ForegroundCheck: Equatable {
        /// Connected and session-ready by every flag: prove it with one round trip
        /// (`requestSnapshot`, `foregroundProbeTimeout`) and keep it if the server answers.
        case probe
        /// Not usable as it is: `forceReconnect` at once.
        case rebuild(reason: String)
    }

    /// How a foreground after the keep-alive ended (`lastForegroundOutcome`, tests and logs).
    enum ForegroundOutcome: Equatable {
        case kept
        case rebuilt(reason: String)
    }

    /// The decision, from the state alone. A status flag is never proof by itself (the
    /// 2026-11-12 bug was a socket that said connected with its namespace lost), so even
    /// the best case only earns a probe.
    static func foregroundCheck(managerStatus: SocketIOStatus?, socketStatus: SocketIOStatus?,
                                isConnected: Bool, isSessionReady: Bool) -> ForegroundCheck {
        guard let managerStatus, let socketStatus else { return .rebuild(reason: "no connection") }
        if socketStatus != .connected { return .rebuild(reason: "socket \(socketStatus)") }
        if managerStatus != .connected { return .rebuild(reason: "manager \(managerStatus)") }
        if !isConnected { return .rebuild(reason: "not connected") }
        if !isSessionReady { return .rebuild(reason: "session not ready") }
        return .probe
    }

    /// How long a connection that looks alive has to answer the probe. A live link answers
    /// in well under a second; past this the old path (a new connection) is cheaper than
    /// waiting longer.
    static let foregroundProbeTimeout: TimeInterval = 1.5

    /// Every new manager this service built (`openConnection`): the keep path builds none.
    private(set) var connectionsOpened = 0
    private(set) var lastForegroundOutcome: ForegroundOutcome?
    private var foregroundProbe: ForegroundProbe?
    private var foregroundProbeCount = 0

    /// One probe in flight: the socket it was sent on, its requestId, and the handlers it
    /// added to that socket (removed by id, never `off(event)`, which would remove the
    /// router's stateSnapshot handler too).
    private final class ForegroundProbe {
        let socket: SocketIOClient
        let requestId: String
        let started = Date()
        var handlerIds: [UUID] = []
        var done = false
        init(socket: SocketIOClient, requestId: String) {
            self.socket = socket
            self.requestId = requestId
        }
    }

    /// The foreground after the keep-alive expired (BABOnlineApp). Keeps a connection that
    /// is connected, session-ready and answers a round trip on the same socket within
    /// `foregroundProbeTimeout`; anything else gets `forceReconnect`, as before.
    ///
    /// The probe is `requestSnapshot {requestId: "fg-N", log: false}`, which the server
    /// already answers on the asking socket (`stateSnapshot` with the same requestId: the
    /// table in a game, else `not_in_game`); no wire change. Its answer also goes through
    /// the router like any other snapshot, so in a game it is the table resync the restore's
    /// rejoin would have given (`applySnapshot`). The answer comes after every event the
    /// server sent this socket while the app was away (one ordered stream), so the log they
    /// carried is already in the store: `log: false` keeps the reply small.
    func resumeAfterKeepAlive() {
        if Self.connectionsDisabled { return }
        cancelForegroundProbe()
        lastForegroundOutcome = nil  // until this foreground's check ends
        let check = Self.foregroundCheck(managerStatus: manager?.status, socketStatus: socket?.status,
                                         isConnected: isConnected, isSessionReady: isSessionReady)
        switch check {
        case .rebuild(let reason):
            rebuildAfterForeground(reason: reason)
        case .probe:
            guard let socket else { return rebuildAfterForeground(reason: "no connection") }
            startForegroundProbe(on: socket)
        }
    }

    private func startForegroundProbe(on socket: SocketIOClient) {
        foregroundProbeCount += 1
        let probe = ForegroundProbe(socket: socket, requestId: "fg-\(foregroundProbeCount)")
        foregroundProbe = probe
        isForegroundProbing = true
        print("[Socket] Foreground: probing connection \(socket.sid ?? "?") (\(probe.requestId))")

        probe.handlerIds.append(socket.on(SocketEvents.Server.stateSnapshot) { [weak self, weak probe] data, _ in
            guard let probe, (data.first as? [String: Any])?["requestId"] as? String == probe.requestId else { return }
            DispatchQueue.main.async { self?.finishForegroundProbe(probe, alive: true, why: "answered") }
        })
        // the connection failing while we wait: no need to wait out the bound
        probe.handlerIds.append(socket.on(clientEvent: .statusChange) { [weak self, weak probe] data, _ in
            guard let probe, let status = data.first as? SocketIOStatus, status != .connected else { return }
            DispatchQueue.main.async { self?.finishForegroundProbe(probe, alive: false, why: "socket \(status)") }
        })
        probe.handlerIds.append(socket.on(clientEvent: .disconnect) { [weak self, weak probe] _, _ in
            guard let probe else { return }
            DispatchQueue.main.async { self?.finishForegroundProbe(probe, alive: false, why: "disconnected") }
        })

        socket.emit(SocketEvents.Client.requestSnapshot, ["requestId": probe.requestId, "log": false, "customPics": false])

        DispatchQueue.main.asyncAfter(deadline: .now() + Self.foregroundProbeTimeout) { [weak self, weak probe] in
            guard let probe else { return }
            self?.finishForegroundProbe(probe, alive: false, why: "unanswered")
        }
    }

    private func finishForegroundProbe(_ probe: ForegroundProbe, alive: Bool, why: String) {
        guard !probe.done else { return }
        probe.done = true
        for id in probe.handlerIds { probe.socket.off(id: id) }
        let current = foregroundProbe === probe
        if current { foregroundProbe = nil }
        // cleared after the rebuild below, if any: its session gate (isSessionReady false) is
        // up by then, so the main-room actions never come on in between
        defer { if current { isForegroundProbing = false } }
        // replaced meanwhile (sign-out, a newer foreground): that path owns the connection now
        guard socket === probe.socket else { return }
        let ms = Int(Date().timeIntervalSince(probe.started) * 1000)
        if alive {
            lastForegroundOutcome = .kept
            print("[Socket] Foreground: connection kept (\(probe.requestId) answered in \(ms) ms)")
        } else {
            rebuildAfterForeground(reason: "probe \(why) after \(ms) ms")
        }
    }

    /// A probe that has not finished does nothing more (background, sign-out, a rebuild).
    private func cancelForegroundProbe() {
        guard let probe = foregroundProbe else { return }
        foregroundProbe = nil
        isForegroundProbing = false
        probe.done = true
        for id in probe.handlerIds { probe.socket.off(id: id) }
    }

    #if DEBUG
    /// UI fixtures only (`-uiForegroundProbe YES`): hold the moment a foreground probe is in
    /// flight, with no socket.
    func holdForegroundProbeForFixture() { isForegroundProbing = true }
    /// UI fixtures only (`-uiGateFlip`): the probe answered.
    func releaseForegroundProbeForFixture() { isForegroundProbing = false }
    #endif

    private func rebuildAfterForeground(reason: String) {
        lastForegroundOutcome = .rebuilt(reason: reason)
        print("[Socket] Foreground: rebuilding connection (\(reason))")
        forceReconnect()
    }

    /// The socket's status changed (statusChange): any status but connected means it cannot
    /// emit, so `isConnected` is false until the next `.connect` sets it (the connected
    /// status itself is left to `.connect`, which also starts the restore).
    func noteStatus(_ status: SocketIOStatus) {
        if status != .connected {
            isConnected = false
            isSessionReady = false
        }
    }

    /// The server answered sign-in, sign-up or the restore with success and the follow-up
    /// (joinMainRoom, rejoinGame or joinTournament) has been emitted: a main-room action
    /// sent now reaches the server after it, so the restore's joinMainRoom can no longer
    /// undo it (a New Game tap between `.connect` and the restore's answer made a lobby
    /// that the joinMainRoom then left at once).
    func noteSessionEstablished() {
        isSessionReady = true
        restoreWait = nil
        unansweredRebuilds = 0
    }

    // MARK: - The restore's answer

    /// How long a restore sent on a connected socket may go unanswered before the connection
    /// is rebuilt (`restoreSent`), the first time. The server answers every restore it
    /// receives (a failure too) unless the socket closed meanwhile; well under a second on a
    /// live link.
    static var restoreAnswerWait: TimeInterval = 5
    /// The longest wait (`currentRestoreAnswerWait`).
    static var restoreAnswerWaitCap: TimeInterval = 30

    /// Connections rebuilt in a row because their restore went unanswered, since the last
    /// session (`noteSessionEstablished`) or sign-out (`disconnect`). Each one doubles the next
    /// wait, so a server that answers, but later than `restoreAnswerWait` (a restore waits on
    /// the database: up to 10 s while the server starts, and each Mongo operation up to its
    /// 5 s server selection timeout in a blip), is still waited for long enough to be heard:
    /// with a fixed wait every restore was cut off just before its answer and the gate never
    /// opened, the app building a new connection every 5 s against a server already slow.
    /// A failure answered (`restoreAnswered`) keeps it: a "Database error" can come as late.
    private var unansweredRebuilds = 0
    /// The wait for the next restore: `restoreAnswerWait`, doubled per unanswered rebuild in
    /// a row, at most `restoreAnswerWaitCap` (5, 10, 20, 30, 30 s...).
    var currentRestoreAnswerWait: TimeInterval {
        min(Self.restoreAnswerWait * pow(2, Double(min(unansweredRebuilds, 16))), Self.restoreAnswerWaitCap)
    }

    /// The restore waiting for its answer: the connection it went out on (`connectionsOpened`
    /// when it was built: a socket's address can be reused by the next one), its round, and
    /// how long it is given.
    private var restoreWait: (connection: Int, round: Int, seconds: TimeInterval)?
    private var restoreWaitRounds = 0

    /// A restore went out on `socket` (`.connect`, or a retry after a retryable failure).
    /// The session gate (`isSessionReady`) opens only on the server's answer, and nothing
    /// else asks again on a socket that stays connected: a restore lost on the way (owner
    /// 2026-11-27 on the open Duo: "the start game spade can be greyed out" after a
    /// reconnect, with the connection toast gone) left New Game, Join and Spectate off until
    /// the app was backgrounded past the keep-alive. Socket.IO-Client-Swift can lose it while
    /// it overlaps handshakes on a slow link (iOSClient/CLAUDE.md, iOS reconnect after a
    /// background): `SocketEngine.write` drops a packet while the engine is between two
    /// sessions, and a namespace connect answered on the session being replaced raises
    /// `.connect` for a socket the next session never joins. Unanswered after
    /// `currentRestoreAnswerWait` on the same connection, still connected: a new connection
    /// (`forceReconnect`), whose own restore opens the gate, and given twice as long (a slow
    /// server, not a lost restore, is heard on a later round). Nothing is let through early.
    func restoreSent(on socket: SocketIOClient) {
        guard socket === self.socket else { return }
        restoreWaitRounds += 1
        let wait = (connection: connectionsOpened, round: restoreWaitRounds, seconds: currentRestoreAnswerWait)
        restoreWait = wait
        DispatchQueue.main.asyncAfter(deadline: .now() + wait.seconds) { [weak self] in
            self?.restoreWaitEnded(wait)
        }
    }

    /// The server answered the restore (a failure too: the retry or the sign-in screen takes
    /// it from there).
    func restoreAnswered() {
        restoreWait = nil
    }

    private func restoreWaitEnded(_ wait: (connection: Int, round: Int, seconds: TimeInterval)) {
        guard let pending = restoreWait, pending.connection == wait.connection, pending.round == wait.round else { return }
        restoreWait = nil
        guard let socket, connectionsOpened == wait.connection, isConnected, !isSessionReady,
              authState?.hasStoredSession == true else { return }
        let state = "manager \(manager.map { "\($0.status)" } ?? "-"), socket \(socket.status)"
        unansweredRebuilds += 1
        print("[Socket] Restore unanswered after \(wait.seconds) s (\(state)): rebuilding connection, next wait \(currentRestoreAnswerWait) s")
        ErrorReporter.shared.report(kind: "restoreUnanswered",
                                    message: "no restore answer after \(Int(wait.seconds)) s (\(state))")
        forceReconnect()
    }

    func disconnect() {
        cancelForegroundProbe()
        restoreWait = nil
        unansweredRebuilds = 0
        if let manager, let socket { Self.retire(manager: manager, socket: socket) }
        socket = nil
        manager = nil
        DispatchQueue.main.async {
            self.isConnected = false
            self.isSessionReady = false
        }
    }

    // MARK: - Background Keep-Alive

    /// Begin a background task to keep the socket alive during brief app switches (~30s).
    func beginBackgroundKeepAlive() {
        // a probe still waiting would time out at the next foreground and replace a
        // connection that foreground has its own check for
        cancelForegroundProbe()
        guard keepAlive.begin(expired: { [weak self] in self?.endBackgroundKeepAlive() }) else { return }
        print("[Socket] Background keep-alive started")
        #if DEBUG
        // Live checks only (`-keepAliveLimit <s>`, LiveForegroundResumeTests): end the keep-alive
        // after s seconds as its expiration would; a simulator's background task can outlive
        // a device's ~30 s (150 s seen under XCUITest), so the path after it is never reached.
        let limit = UserDefaults.standard.double(forKey: "keepAliveLimit")
        if limit > 0 {
            let id = keepAlive.token
            DispatchQueue.main.asyncAfter(deadline: .now() + limit) { [weak self] in
                guard let self, self.keepAlive.token == id else { return }
                print("[Socket] Background keep-alive expired (-keepAliveLimit \(limit))")
                self.endBackgroundKeepAlive()
            }
        }
        #endif
    }

    /// End the background task (called on return to foreground or expiration).
    func endBackgroundKeepAlive() {
        guard keepAlive.end() else { return }
        print("[Socket] Background keep-alive ended")
    }

    // MARK: - Emit

    /// Emit event with no data
    func emit(_ event: String) {
        #if DEBUG
        UIFixture.recordSent(event, [:])
        #endif
        socket?.emit(event)
    }

    /// Emit event with a single dictionary payload
    func emit(_ event: String, _ data: [String: Any]) {
        #if DEBUG
        UIFixture.recordSent(event, data)
        #endif
        socket?.emit(event, data)
    }

    // MARK: - Listeners

    func on(_ event: String, callback: @escaping ([Any], SocketAckEmitter) -> Void) {
        socket?.on(event, callback: callback)
    }
}
