import Foundation

/// `profileResponse`, `profilePicUpdateResponse`, `profilePicUploadResponse` and
/// `playerProfileResponse` -> ProfileState (decoding and failures: ProfileState's apply functions);
/// `badgesAwarded` (private, the clientHello cap `badges`) -> the badge toast's queue (BadgeAwards)
/// and my cached profile marked old; `gameEnd` -> its players' cached profiles marked old;
/// `searchPlayersResponse` -> the Players sheet's search (PlayerSearchState, owner 2026-11-27);
/// `playerCardsResponse` -> the Players sheet's online list pictures (PlayerSearchState.applyCards);
/// `gameHistoryResponse` / `gameDetailResponse` -> Game History in the Settings sheet (GameHistoryState).
final class ProfileSocketHandler {
    private let socket: SocketService
    private let profileState: ProfileState
    private let badgeAwards: BadgeAwards
    private let playerSearch: PlayerSearchState
    private let gameHistory: GameHistoryState

    init(socket: SocketService, profileState: ProfileState, badgeAwards: BadgeAwards = .shared,
         playerSearch: PlayerSearchState = .shared, gameHistory: GameHistoryState = .shared) {
        self.socket = socket
        self.profileState = profileState
        self.badgeAwards = badgeAwards
        self.playerSearch = playerSearch
        self.gameHistory = gameHistory
    }

    func register() {
        on(SocketEvents.Server.profileResponse) { $0.applyOwn(response: $1) }
        on(SocketEvents.Server.profilePicUpdateResponse) { $0.applyStockPic(response: $1) }
        on(SocketEvents.Server.profilePicUploadResponse) { $0.applyUpload(response: $1) }
        on(SocketEvents.Server.playerProfileResponse) { $0.applyPlayer(response: $1) }
        socket.on(SocketEvents.Server.badgesAwarded) { [weak self] data, _ in
            guard let self, let dict = data.first as? [String: Any] else { return }
            DispatchQueue.main.async {
                self.badgeAwards.receive(dict)
                self.profileState.badgesAwarded()  // my cached profile is old
            }
        }
        // a game's end changes its players' stats: their cached profiles are old (the table's own
        // gameEnd handler is GameSocketHandler's; the library keeps both)
        socket.on(SocketEvents.Server.gameEnd) { [weak self] data, _ in
            guard let self, let dict = data.first as? [String: Any] else { return }
            DispatchQueue.main.async { self.profileState.gameEnded(dict) }
        }
        socket.on(SocketEvents.Server.searchPlayersResponse) { [weak self] data, _ in
            guard let self, let dict = data.first as? [String: Any] else { return }
            DispatchQueue.main.async { self.playerSearch.apply(response: dict) }
        }
        socket.on(SocketEvents.Server.playerCardsResponse) { [weak self] data, _ in
            guard let self, let dict = data.first as? [String: Any] else { return }
            DispatchQueue.main.async { self.playerSearch.applyCards(response: dict) }
        }
        socket.on(SocketEvents.Server.gameHistoryResponse) { [weak self] data, _ in
            guard let self, let dict = data.first as? [String: Any] else { return }
            DispatchQueue.main.async { self.gameHistory.applyList(response: dict) }
        }
        socket.on(SocketEvents.Server.gameDetailResponse) { [weak self] data, _ in
            guard let self, let dict = data.first as? [String: Any] else { return }
            DispatchQueue.main.async { self.gameHistory.applyDetail(response: dict) }
        }
        // a rate-limited profile request or search is answered with serverError: the waiting
        // request fails with it (no toast); a refused playerCards just keeps the initials
        socket.claimProfileServerError = { [weak self] dict in
            guard let self else { return false }
            return self.profileState.applyServerError(dict) || self.playerSearch.applyServerError(dict)
                || self.playerSearch.applyCardsServerError(dict) || self.gameHistory.applyServerError(dict)
        }
    }

    private func on(_ event: String, _ apply: @escaping (ProfileState, [String: Any]) -> Void) {
        socket.on(event) { [weak self] data, _ in
            guard let self, let dict = data.first as? [String: Any] else { return }
            DispatchQueue.main.async { apply(self.profileState, dict) }
        }
    }
}
