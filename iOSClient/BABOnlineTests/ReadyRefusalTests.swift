import XCTest
@testable import BAB_Online

/// My Ready / Unready refused by the server (ReadyRefusal, 2026-12-06): the lobby shows my real
/// flag again (the tap flipped the button before the answer), the toast still shows, and the
/// first refusal per launch is one `clientError` kind `readyRefused` (never the table full,
/// never a name or chat). The button's own reaction is `LobbyReadyRefusedUITests`.
final class ReadyRefusalTests: XCTestCase {
    private var service: SocketService { SocketService.shared }  // the app skips its socket under XCTest
    private var auth: AuthState!
    private var app: AppState!
    private var lobby: LobbyState!
    private var handler: LobbySocketHandler!
    private var sent: [[String: Any]] = []
    private let suite = "ReadyRefusalTests"

    private static func refused(_ message: String, _ handler: String = "playerReady") -> [String: Any] {
        ["code": "rejected", "message": message, "handler": handler]
    }

    private static func player(_ name: String, ready: Bool, bot: Bool = false) -> LobbyPlayer {
        LobbyPlayer(id: bot ? "bot:\(name)" : "sid-\(name)", username: name, pic: nil, isReady: ready, isBot: bot)
    }

    @MainActor
    override func setUp() {
        super.setUp()
        auth = AuthState()
        auth.username = "ivy"
        app = AppState()
        app.screen = .gameLobby
        lobby = LobbyState()
        lobby.lobbyId = "L1"
        lobby.players = [Self.player("ivy", ready: false), Self.player("kim", ready: true)]
        service.authState = auth
        service.serverError = nil
        handler = LobbySocketHandler(socket: service, mainRoomState: MainRoomState(), lobbyState: lobby,
                                     appState: app, gameState: GameState(), safetyState: SafetyState())
        sent = []
    }

    @MainActor
    override func tearDown() {
        service.authState = nil
        service.claimServerError = nil
        service.serverError = nil
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func reporter() -> ErrorReporter {
        let r = ErrorReporter(build: "10", defaults: UserDefaults(suiteName: suite)!)
        r.sender = { [unowned self] payload in sent.append(payload); return true }
        return r
    }

    // MARK: - The rules

    func testOnlyMyReadyAndUnreadyAreRefusals() {
        XCTAssertTrue(ReadyRefusal.isRefusal(Self.refused("Not in a lobby")))
        XCTAssertTrue(ReadyRefusal.isRefusal(Self.refused("Lobby not found", "playerUnready")))
        XCTAssertFalse(ReadyRefusal.isRefusal(Self.refused("Lobby not found", "joinLobby")))
        XCTAssertFalse(ReadyRefusal.isRefusal(["code": "rejected", "message": "Not in a lobby"]), "no handler: not ours")
    }

    func testTheButtonShowsMyFlagInTheServersListElseNotReady() {
        let listed = [Self.player("ivy", ready: true), Self.player("kim", ready: false)]
        XCTAssertTrue(ReadyRefusal.readyAfterRefusal(me: "ivy", players: listed), "an Unready refused: still ready")
        XCTAssertFalse(ReadyRefusal.readyAfterRefusal(me: "kim", players: listed), "a Ready refused: not ready")
        XCTAssertFalse(ReadyRefusal.readyAfterRefusal(me: "max", players: listed), "no row of mine: not ready")
        XCTAssertFalse(ReadyRefusal.readyAfterRefusal(me: "Mary", players: [Self.player("Mary", ready: true, bot: true)]),
                       "a bot of the same name is not me")
        XCTAssertFalse(ReadyRefusal.readyAfterRefusal(me: nil, players: listed))
        XCTAssertFalse(ReadyRefusal.readyAfterRefusal(me: "ivy", players: []))
    }

    func testTheReportSaysWhatStateTheLobbyWasIn() throws {
        let message = try XCTUnwrap(ReadyRefusal.reportMessage(Self.refused("Not in a lobby"), screen: "gameLobby", inLobby: true,
                                                               rejoining: false, listed: true, connected: true, sessionReady: true))
        XCTAssertEqual(message, "playerReady refused: Not in a lobby (screen gameLobby, lobby set, rejoining false, "
                       + "listed true, connected true, session true)")
        XCTAssertNil(ReadyRefusal.reportMessage(Self.refused(ReadyRefusal.tableFull), screen: "gameLobby", inLobby: true,
                                                rejoining: false, listed: true, connected: true, sessionReady: true),
                     "the table full is an answer, not a failure")
        XCTAssertNotNil(ErrorReporter.makeReport(kind: ReadyRefusal.reportKind, message: message), "a kind the server accepts")
    }

    /// The server's wording of the table full (GameManager TABLE_FULL) is the one not reported.
    func testTheTableFullWordsAreTheServers() throws {
        let gm = try String(contentsOf: Self.repoRoot.appendingPathComponent("server/game/GameManager.js"), encoding: .utf8)
        XCTAssertTrue(gm.contains("const TABLE_FULL = \"\(ReadyRefusal.tableFull)\";"), "GameManager.TABLE_FULL changed")
    }

    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    // MARK: - The handler

    @MainActor
    func testARefusalIsCountedAndReportedOncePerLaunch() throws {
        let r = reporter()
        handler.noteReadyRefused(Self.refused("Not in a lobby"), reporter: r)
        XCTAssertEqual(lobby.readyRefusals, 1)
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?["kind"] as? String, "readyRefused")
        let message = try XCTUnwrap(sent.first?["message"] as? String)
        XCTAssertTrue(message.hasPrefix("playerReady refused: Not in a lobby (screen gameLobby, lobby set, rejoining false, listed true"),
                      message)
        XCTAssertFalse(message.contains("ivy") || message.contains("kim"), "no names: \(message)")

        handler.noteReadyRefused(Self.refused("Lobby not found", "playerUnready"), reporter: r)
        XCTAssertEqual(lobby.readyRefusals, 2, "every refusal shows the truth again")
        XCTAssertEqual(sent.count, 1, "one report per launch")
    }

    @MainActor
    func testTheTableFullIsCountedButNotReported() {
        handler.noteReadyRefused(Self.refused(ReadyRefusal.tableFull), reporter: reporter())
        XCTAssertEqual(lobby.readyRefusals, 1)
        XCTAssertTrue(sent.isEmpty)
    }

    @MainActor
    func testOtherFailuresAreLeftAlone() {
        handler.noteReadyRefused(Self.refused("Lobby is full", "joinLobby"), reporter: reporter())
        handler.noteReadyRefused(["code": "rateLimit", "message": "Too many requests", "handler": "lobbyChat"], reporter: reporter())
        XCTAssertEqual(lobby.readyRefusals, 0)
        XCTAssertTrue(sent.isEmpty)
    }

    /// Through the socket's serverError path: counted, and the toast still shows (not claimed).
    @MainActor
    func testTheRefusalStillShowsItsToast() {
        handler.register()  // sets the claim (no socket: no handlers)
        service.handleServerError(Self.refused("Not in a lobby"), channel: .serverError)
        XCTAssertEqual(lobby.readyRefusals, 1)
        XCTAssertEqual(service.serverError?.message, "Not in a lobby")
        // the same failure's twin on the other channel is one failure
        service.handleServerError(Self.refused("Not in a lobby"), channel: .error)
        XCTAssertEqual(lobby.readyRefusals, 1)
        // a second tap refused again is counted again
        service.handleServerError(Self.refused("Not in a lobby"), channel: .serverError)
        XCTAssertEqual(lobby.readyRefusals, 2)
    }
}
