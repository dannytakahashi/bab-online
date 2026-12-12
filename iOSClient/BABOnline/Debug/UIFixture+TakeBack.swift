#if DEBUG
import Foundation

/// "Take back control" in fixture mode (TakeBackUITests; no server): the button's /active shows
/// in "fixture.sent", and `-uiTakeBack answer|refuse|held` answers it 0.6 s later as the server
/// would: `answer` with the room's playerActiveMode for my seat (the seat is mine again: the pill
/// goes), `refuse` with serverError {handler: chatMessage} ("Not in lazy mode.": the button may be
/// tapped again at once), `held` with the paused table's hold line (the tap keeps waiting, with no
/// lapse, as it does until the resume). Without it nothing answers: the tap lapses after TakeBackRules.wait.
/// `-uiTakeBackLazy YES`: 1.5 s after launch a bot takes my seat as the AFK takeover does (the
/// room's playerLazyMode for it), on any seated table fixture: `bidding-mid` (my bid sheet goes),
/// `gyb-playing` (the three-seat table).
extension UIFixture {
    static let takeBackMode: String? = isActive ? UserDefaults.standard.string(forKey: "uiTakeBack") : nil
    static let takeBackGoesLazy: Bool = isActive && UserDefaults.standard.bool(forKey: "uiTakeBackLazy")

    /// The table store the answers go to (set by `seedTakeBack`).
    @MainActor private static weak var takeBackStore: GameState?

    @MainActor
    static func seedTakeBack(_ store: GameState, auth: AuthState) {
        takeBackStore = store
        if takeBackMode != nil { auth.isAuthenticated = true }  // the toast layer (the refusal)
        guard takeBackGoesLazy else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            MainActor.assumeIsolated {
                guard let store = takeBackStore, let me = store.state.table.viewer.position,
                      store.state.table.viewer.role == .seat else { return }
                let owner = store.state.players.seats[me]?.ownerUsername ?? store.state.table.me.username ?? "me"
                _ = store.apply(serverEvent: "playerLazyMode", payload: [[
                    "position": me, "botUsername": "\u{1F916} Sharon", "botPic": 75, "originalUsername": owner,
                    "seq": (store.state.sync.lastSeq ?? 0) + 1,
                ] as [String: Any]])
            }
        }
    }

    /// recordSent's "/active": answered as `-uiTakeBack` says.
    static func answerTakeBackLater() {
        guard let mode = takeBackMode else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { MainActor.assumeIsolated { answerTakeBack(mode) } }
    }

    @MainActor
    private static func answerTakeBack(_ mode: String) {
        guard let store = takeBackStore, let me = store.state.table.viewer.position else { return }
        switch mode {
        case "answer":
            let owner = store.state.players.seats[me]?.ownerUsername ?? store.state.table.me.username ?? "me"
            _ = store.apply(serverEvent: "playerActiveMode", payload: [[
                "position": me, "username": owner, "pic": 5, "seq": (store.state.sync.lastSeq ?? 0) + 1,
            ] as [String: Any]])
        case "refuse", "held":
            let dict: [String: Any] = ["code": "rejected", "handler": "chatMessage",
                                       "message": mode == "held" ? TakeBackRules.heldLine : "Not in lazy mode."]
            SocketService.shared.serverError = NoticeText.serverError(dict)
            SocketService.routeTableError(dict, to: store)
        default:
            break
        }
    }
}
#endif
