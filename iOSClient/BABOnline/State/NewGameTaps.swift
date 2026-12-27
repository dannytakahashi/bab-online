import Foundation
import Combine

/// Runs a tapped newGame notification (the iOS AppDelegate's and the Mac's MacNotificationClicks
/// `didReceive`) against the app's state, by `NewGameRoute`:
/// - in the main room with the session up: Join, through the main room's own path
///   (`LobbyEmitter.joinLobby`);
/// - signed out, connecting or restoring: kept, and joined once the main room is ready, within
///   `NewGameRoute.holdFor` (a tap kept while the restore lands in a lobby or at a table is
///   dropped there);
/// - in a lobby, a tournament, at a table or watching one: nothing more than the app opening.
/// The join never goes out while the app is still coming to the front: it waits until the app is
/// in front and `settle` has passed, so the foreground's own `joinMainRoom` (MainRoomView after a
/// background) and connection probe go out first; a `joinMainRoom` after the join would run the
/// server's Leave flow and take the player back out of the lobby. For the same reason it waits
/// until the main room is on screen (`mainRoomAppeared`): after a cold start the session is back
/// while the boot splash still covers it, and the room sends its own `joinMainRoom` as it appears.
/// A join the server refuses (the lobby is gone, private, full or started) stays in the main room
/// with the toast "That game isn't open anymore." or, when the host's game is listed in progress,
/// "That game has already started." with Watch (`LobbyEmitter.joinAsSpectator`, the Spectate
/// path); the server's own words for it ("Lobby not found") never show.
@MainActor
final class NewGameTaps {
    static let shared = NewGameTaps()

    /// Where the app is now (`NewGameRoute.place`).
    var place: () -> NewGameRoute.Place = { .waiting }
    /// Joins a lobby (`LobbyEmitter.joinLobby`).
    var join: (String) -> Void = { LobbyEmitter.joinLobby(lobbyId: $0) }
    /// Watches a game in progress (`LobbyEmitter.joinAsSpectator`).
    var spectate: (String) -> Void = { LobbyEmitter.joinAsSpectator(gameId: $0) }
    /// The main room's games in progress (`MainRoomState.inProgressGames`).
    var gamesInProgress: () -> [Lobby] = { [] }
    /// Shows a toast (`SocketService.serverError`).
    var notify: (ServerErrorNotice) -> Void = { SocketService.shared.serverError = $0 }
    var now: () -> Date = Date.init
    /// Whether the app is in front (`SystemPushCenter.appIsFront`).
    var isFront: () -> Bool = { true }
    /// Runs the closure after a delay (the main queue).
    var later: (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, run in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { run() } }
    }
    /// How long after the app is in front a tap may join.
    var settle: TimeInterval = NewGameTaps.settleTime
    static let settleTime: TimeInterval = 0.75

    /// A tap waiting for the main room, when it came, and from when it may join (nil while the
    /// app is not yet in front).
    private(set) var held: (tap: NewGameTap, at: Date, readyAt: Date?)?
    /// The join sent for a tap, waiting for its answer (a refusal is claimed for `answerWindow`).
    private(set) var awaiting: (tap: NewGameTap, at: Date)?
    private var watchers: [AnyCancellable] = []
    /// Main rooms on screen (one, or two for a moment: a leaving one goes after the next came).
    private var mainRoomsShown = 0

    init() {}

    /// Wires the shared instance to the app's state (AppGraph.setupSocket): the place from the
    /// screen and the session gate, re-checked whenever either changes.
    func attach(app: AppState, mainRoom: MainRoomState, socket: SocketService) {
        place = { [weak self, weak app, weak socket] in
            guard let self, let app, let socket else { return .waiting }
            return NewGameRoute.place(screen: app.screen, canSend: socket.canSendMainRoomActions, isShown: self.mainRoomsShown > 0)
        }
        gamesInProgress = { [weak mainRoom] in mainRoom?.inProgressGames ?? [] }
        socket.claimNewGameJoinError = { [weak self] in self?.claim($0) ?? false }
        watchers = [
            app.$screen.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            socket.$isSessionReady.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            socket.$isForegroundProbing.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
        ].map { publisher in
            // after the change has landed (@Published sends before it sets)
            publisher.receive(on: DispatchQueue.main).sink { [weak self] in self?.placeChanged() }
        }
        isFront = { SystemPushCenter.appIsFront }
        watchers.append(NotificationCenter.default.publisher(for: SystemPushCenter.cameToFront)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.cameToFront() })
    }

    /// A newGame notification was tapped (or clicked on the Mac).
    func tapped(_ tap: NewGameTap) {
        let decision = NewGameRoute.decide(tap, at: place())
        print("[Push] newGame tap for lobby \(tap.lobbyId): \(decision)")
        switch decision {
        case let .join(tap), let .hold(tap):
            held = (tap, now(), nil)
            if isFront() { cameToFront() }
        case .ignore:
            held = nil
        }
    }

    /// The main room came on screen and has sent its `joinMainRoom` (MainRoomView's onAppear).
    func mainRoomAppeared() {
        mainRoomsShown += 1
        placeChanged()
    }

    /// The main room left the screen.
    func mainRoomDisappeared() {
        mainRoomsShown = max(0, mainRoomsShown - 1)
    }

    /// The app is in front: a held tap may join once `settle` has passed.
    func cameToFront() {
        guard let h = held, h.readyAt == nil else { return }
        held = (h.tap, h.at, now().addingTimeInterval(settle))
        if settle > 0 {
            later(settle) { [weak self] in self?.placeChanged() }
        } else {
            placeChanged()
        }
    }

    /// The screen or the session changed: a held tap joins once the main room is ready, and is
    /// dropped when the app lands in a lobby or a game first, or when it has waited too long.
    func placeChanged() {
        // joined (the lobby's screen), or no answer in time: a later refusal is not this tap's
        if let a = awaiting, place() == .busy || now().timeIntervalSince(a.at) >= NewGameRefusal.answerWindow { awaiting = nil }
        guard let h = held else { return }
        guard NewGameRoute.isLive(heldAt: h.at, now: now()) else { held = nil; return }
        switch place() {
        case .mainRoom:
            guard let readyAt = h.readyAt, now() >= readyAt else { break }
            held = nil
            send(h.tap)
        case .busy:
            held = nil
        case .waiting:
            break
        }
    }

    private func send(_ tap: NewGameTap) {
        awaiting = (tap, now())
        join(tap.lobbyId)
    }

    /// A serverError (SocketService.handleServerError): true when it is the refusal of this
    /// tap's join, which then shows the toast in the player's words instead of the server's.
    func claim(_ dict: [String: Any]) -> Bool {
        guard let a = awaiting, dict["handler"] as? String == SocketEvents.Client.joinLobby else { return false }
        awaiting = nil
        guard now().timeIntervalSince(a.at) < NewGameRefusal.answerWindow else { return false }
        // a rate limit or a bad payload is not about the lobby: the usual toast
        if let code = dict["code"] as? String, code != "rejected" { return false }
        let refusal = NewGameRefusal.of(host: a.tap.host, games: gamesInProgress())
        print("[Push] newGame join refused (\(dict["message"] as? String ?? "-")): \(refusal)")
        var notice = ServerErrorNotice(message: refusal.text, kind: .info)
        if case let .started(gameId) = refusal {
            notice.action = NoticeAction(title: NewGameRefusal.watchTitle, identifier: "newGame.watch") { [weak self] in
                guard let self, self.place() == .mainRoom else { return }
                self.spectate(gameId)
            }
        }
        notify(notice)
        return true
    }
}
