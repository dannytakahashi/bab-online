import Foundation
import Combine

/// Game History's requests (owner 2026-11-28; the models are GameHistory.swift, the pages
/// Views/Profile/GameHistory*): c2s `getGameHistory {before?}` -> s2c `gameHistoryResponse`, 20
/// games at a time, newest first, and c2s `getGameDetail {gameId}` -> s2c `gameDetailResponse`.
/// The list is asked for on each opening, a game once per opening. A reply is taken only for
/// what is still asked: the first page while it is waited for (or the list is empty), a later
/// page when its echoed `before` is the list's last row's (the web's rule), a game by its
/// echoed id. No answer in 10 s, a failure reply, a refusal (the rate limit, `serverError`) and
/// no session each say so on the page with Try again; a new session (a reconnect) asks again
/// for what its old socket never answered. Main thread only (the socket handler hops to it).
final class GameHistoryState: ObservableObject {
    static let shared = GameHistoryState()

    enum ListPhase: Equatable {
        /// The first page is asked for (or about to be).
        case loading
        case loaded
        /// The first page could not be had: a line and Try again.
        case failed(String)
    }

    @Published private(set) var phase: ListPhase = .loading
    @Published private(set) var games: [GameHistory.Game] = []
    /// Older games exist.
    @Published private(set) var more = false
    @Published private(set) var loadingMore = false
    /// The next page could not be had: the line over Try again, under the rows.
    @Published private(set) var moreFailure: String?
    /// The games read back this opening, by gameId.
    @Published private(set) var details: [String: GameHistory.Detail] = [:]
    @Published private(set) var detailFailures: [String: String] = [:]

    static let listFailed = "Could not load your games. Try again."
    static let detailFailed = "Could not load that game. Try again."
    static let detailGone = "That game is no longer available."
    static let offline = "You're not connected. Your games load once you're back online."
    static let offlineDetail = "You're not connected. The game loads once you're back online."
    static let empty = "No games here yet. Games you finish with four players are kept from now on."
    /// gameDetailResponse's failure for a game that is gone or not mine (server historyHandlers.js;
    /// server/socket/__tests__/iosCopies.test.js holds this copy to the server's).
    static let gameNotFound = "Game not found"

    // MARK: Requests (tests and fixture mode replace them)

    var sendList: (Int?) -> Void = { before in
        SocketService.shared.emit(SocketEvents.Client.getGameHistory, before.map { ["before": $0] } ?? [:])
    }
    var sendDetail: (String) -> Void = { gameId in
        SocketService.shared.emit(SocketEvents.Client.getGameDetail, ["gameId": gameId])
    }
    /// Can a request be answered (connected and signed in on this socket)?
    var isReady: () -> Bool = { SocketService.shared.isConnected && SocketService.shared.isSessionReady }
    /// Runs `work` after `delay` seconds; the returned closure cancels it.
    var schedule: (TimeInterval, @escaping () -> Void) -> () -> Void = { delay, work in
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return { item.cancel() }
    }
    var timeout: TimeInterval = 10

    private(set) var isOpen = false
    /// The first page waits for its reply.
    private var listWaiting = false
    private var cancelList: (() -> Void)?
    private var cancelMore: (() -> Void)?
    /// The games asked for and not answered, oldest first.
    private(set) var detailsWaiting: [String] = []
    private var cancelDetail: [String: () -> Void] = [:]

    // MARK: - Opening and closing

    /// The list's page came up (pushed, not returned to): nothing kept, the first page asked for.
    func open() {
        close()
        isOpen = true
        requestList()
    }

    /// The Settings sheet closed (or the list was left): nothing kept, nothing waited for.
    func close() {
        isOpen = false
        listWaiting = false
        cancelList?(); cancelList = nil
        cancelMore?(); cancelMore = nil
        cancelDetail.values.forEach { $0() }
        cancelDetail = [:]
        detailsWaiting = []
        phase = .loading
        games = []
        more = false
        loadingMore = false
        moreFailure = nil
        details = [:]
        detailFailures = [:]
    }

    /// A new session (SocketService.isSessionReady again): what the old socket never answered,
    /// and what could not be asked or failed for want of one, is asked again.
    func sessionRestored() {
        guard isOpen else { return }
        switch phase {
        case .failed(Self.offline): requestList()
        case .loading: if listWaiting { requestList() }
        default: break
        }
        if loadingMore {
            loadingMore = false
            requestMore()
        } else if moreFailure == Self.offline {
            requestMore()
        }
        for id in detailsWaiting { requestDetail(id) }
        for (id, line) in detailFailures where line == Self.offlineDetail { requestDetail(id) }
    }

    // MARK: - The list

    /// The first page (the opening, Try again).
    func requestList() {
        cancelList?(); cancelList = nil
        guard isOpen else { return }
        guard isReady() else {
            listWaiting = false
            phase = .failed(Self.offline)
            return
        }
        listWaiting = true
        phase = .loading
        cancelList = schedule(timeout) { [weak self] in
            guard let self, self.listWaiting else { return }
            self.failList()
        }
        sendList(nil)
    }

    /// The next page: the last row came on screen, Show more or Try again (`retry`: a page that
    /// failed is asked again only by a tap, so a scroll over the last row never repeats it).
    func requestMore(retry: Bool = true) {
        guard isOpen, phase == .loaded, more, !loadingMore, let last = games.last, retry || moreFailure == nil else { return }
        moreFailure = nil
        guard isReady() else {
            moreFailure = Self.offline
            return
        }
        loadingMore = true
        cancelMore?()
        cancelMore = schedule(timeout) { [weak self] in
            guard let self, self.loadingMore else { return }
            self.failMore()
        }
        sendList(last.completedAt)
    }

    private func failList() {
        listWaiting = false
        cancelList?(); cancelList = nil
        phase = .failed(Self.listFailed)
    }

    private func failMore() {
        loadingMore = false
        cancelMore?(); cancelMore = nil
        moreFailure = Self.listFailed
    }

    /// gameHistoryResponse. Returns whether it was taken.
    @discardableResult
    func applyList(response dict: [String: Any]) -> Bool {
        guard isOpen else { return false }
        let before = GameHistory.int(dict["before"])
        let success = dict["success"] as? Bool == true
        if let before {
            // a page for another place in the list (a late reply): dropped
            guard let last = games.last, last.completedAt == before, phase == .loaded else { return false }
            guard success else {
                guard loadingMore else { return false }
                failMore()
                return true
            }
            let have = Set(games.map(\.gameId))
            let page = Self.games(dict).filter { !have.contains($0.gameId) }
            loadingMore = false
            cancelMore?(); cancelMore = nil
            moreFailure = nil
            games += page
            // a page with nothing new cannot be paged past (the next `before` would be the same)
            more = dict["more"] as? Bool == true && !page.isEmpty
            return true
        }
        guard success else {
            guard listWaiting else { return false }
            failList()
            return true
        }
        // a late first page (its request timed out and was asked again) never replaces a list
        // that has already come
        guard listWaiting || games.isEmpty else { return false }
        listWaiting = false
        cancelList?(); cancelList = nil
        games = Self.games(dict)
        more = dict["more"] as? Bool == true && !games.isEmpty
        phase = .loaded
        return true
    }

    private static func games(_ dict: [String: Any]) -> [GameHistory.Game] {
        var seen = Set<String>()
        return (dict["games"] as? [Any] ?? []).compactMap(GameHistory.Game.from).filter { seen.insert($0.gameId).inserted }
    }

    // MARK: - A game

    /// The game's page came up, or Try again: asked once per opening unless it failed.
    func requestDetail(_ gameId: String) {
        guard isOpen, details[gameId] == nil else { return }
        detailFailures[gameId] = nil
        endDetail(gameId)
        guard isReady() else {
            detailFailures[gameId] = Self.offlineDetail
            return
        }
        detailsWaiting.append(gameId)
        cancelDetail[gameId] = schedule(timeout) { [weak self] in
            guard let self, self.detailsWaiting.contains(gameId) else { return }
            self.failDetail(gameId, Self.detailFailed)
        }
        sendDetail(gameId)
    }

    /// The page came up: asked for unless it is here or already waited for.
    func openDetail(_ gameId: String) {
        guard !detailsWaiting.contains(gameId) else { return }
        requestDetail(gameId)
    }

    private func endDetail(_ gameId: String) {
        detailsWaiting.removeAll { $0 == gameId }
        cancelDetail.removeValue(forKey: gameId)?()
    }

    private func failDetail(_ gameId: String, _ line: String) {
        endDetail(gameId)
        detailFailures[gameId] = line
    }

    /// gameDetailResponse (its gameId echoed on both variants). Returns whether it was taken.
    @discardableResult
    func applyDetail(response dict: [String: Any]) -> Bool {
        guard isOpen, let gameId = StatsWire.string(dict["gameId"]), details[gameId] == nil else { return false }
        if dict["success"] as? Bool == true, let detail = GameHistory.Detail.from(dict["game"]), detail.game.gameId == gameId {
            endDetail(gameId)
            detailFailures[gameId] = nil
            details[gameId] = detail
            return true
        }
        guard detailsWaiting.contains(gameId) else { return false }
        let gone = dict["success"] as? Bool == true || dict["message"] as? String == Self.gameNotFound
        failDetail(gameId, gone ? Self.detailGone : Self.detailFailed)
        return true
    }

    /// serverError for a waiting request (the rate limit: 20 per 10 s): true when it was ours.
    func applyServerError(_ dict: [String: Any]) -> Bool {
        switch dict["handler"] as? String {
        case SocketEvents.Client.getGameHistory:
            if listWaiting { failList(); return true }
            if loadingMore { failMore(); return true }
            return false
        case SocketEvents.Client.getGameDetail:
            // the server does not say which game it refused: the newest one is on screen
            guard let id = detailsWaiting.last else { return false }
            failDetail(id, Self.detailFailed)
            return true
        default:
            return false
        }
    }
}
