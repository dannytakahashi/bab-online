package com.babonline.android.store

import com.babonline.android.contract.SocketEvents
import com.babonline.android.model.GameHistory
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import org.json.JSONObject

sealed interface GameHistoryListPhase {
    data object Loading : GameHistoryListPhase
    data object Loaded : GameHistoryListPhase
    data class Failed(val message: String) : GameHistoryListPhase
}

data class GameHistoryUiState(
    val isOpen: Boolean = false,
    val phase: GameHistoryListPhase = GameHistoryListPhase.Loading,
    val games: List<GameHistory.Game> = emptyList(),
    val more: Boolean = false,
    val loadingMore: Boolean = false,
    val moreFailure: String? = null,
    val details: Map<String, GameHistory.Detail> = emptyMap(),
    val detailFailures: Map<String, String> = emptyMap(),
)

/**
 * Stateful request coordinator for Game History matching iOS `GameHistoryState.swift`.
 * Handles pagination (`before`), 10s timeouts, rate-limit `serverError`, offline recovery,
 * and `sessionRestored()` re-requesting of unanswered calls.
 */
class GameHistoryStore(
    var sendList: (Long?) -> Unit = {},
    var sendDetail: (String) -> Unit = {},
    var isReady: () -> Boolean = { false },
    var schedule: (Long, () -> Unit) -> (() -> Unit) = { _, _ -> {} },
    var timeoutMs: Long = 10_000L,
) {
    private val _state = MutableStateFlow(GameHistoryUiState())
    val state: StateFlow<GameHistoryUiState> = _state.asStateFlow()

    private var listWaiting = false
    private var cancelList: (() -> Unit)? = null
    private var cancelMore: (() -> Unit)? = null
    private val detailsWaiting = mutableListOf<String>()
    private val cancelDetail = mutableMapOf<String, () -> Unit>()

    fun waitingDetailIds(): List<String> = detailsWaiting.toList()

    fun open() {
        close()
        _state.update { it.copy(isOpen = true) }
        requestList()
    }

    fun close() {
        listWaiting = false
        cancelList?.invoke(); cancelList = null
        cancelMore?.invoke(); cancelMore = null
        cancelDetail.values.forEach { it() }
        cancelDetail.clear()
        detailsWaiting.clear()
        _state.value = GameHistoryUiState()
    }

    fun sessionRestored() {
        val s = _state.value
        if (!s.isOpen) return
        when (val p = s.phase) {
            is GameHistoryListPhase.Failed -> if (p.message == OFFLINE) requestList()
            GameHistoryListPhase.Loading -> if (listWaiting) requestList()
            GameHistoryListPhase.Loaded -> Unit
        }
        if (s.loadingMore) {
            _state.update { it.copy(loadingMore = false) }
            requestMore()
        } else if (s.moreFailure == OFFLINE) {
            requestMore()
        }
        for (id in detailsWaiting.toList()) {
            requestDetail(id)
        }
        for ((id, line) in s.detailFailures) {
            if (line == OFFLINE_DETAIL) requestDetail(id)
        }
    }

    fun requestList() {
        cancelList?.invoke(); cancelList = null
        if (!_state.value.isOpen) return
        if (!isReady()) {
            listWaiting = false
            _state.update { it.copy(phase = GameHistoryListPhase.Failed(OFFLINE)) }
            return
        }
        listWaiting = true
        _state.update { it.copy(phase = GameHistoryListPhase.Loading) }
        cancelList = schedule(timeoutMs) {
            if (listWaiting) failList()
        }
        sendList(null)
    }

    fun requestMore(retry: Boolean = true) {
        val s = _state.value
        if (!s.isOpen || s.phase != GameHistoryListPhase.Loaded || !s.more || s.loadingMore) return
        val last = s.games.lastOrNull() ?: return
        if (!retry && s.moreFailure != null) return
        _state.update { it.copy(moreFailure = null) }
        if (!isReady()) {
            _state.update { it.copy(moreFailure = OFFLINE) }
            return
        }
        _state.update { it.copy(loadingMore = true) }
        cancelMore?.invoke()
        cancelMore = schedule(timeoutMs) {
            if (_state.value.loadingMore) failMore()
        }
        sendList(last.completedAt)
    }

    private fun failList() {
        listWaiting = false
        cancelList?.invoke(); cancelList = null
        _state.update { it.copy(phase = GameHistoryListPhase.Failed(LIST_FAILED)) }
    }

    private fun failMore() {
        cancelMore?.invoke(); cancelMore = null
        _state.update { it.copy(loadingMore = false, moreFailure = LIST_FAILED) }
    }

    fun applyListResponse(obj: JSONObject): Boolean {
        val s = _state.value
        if (!s.isOpen) return false
        val before = GameHistory.optStrictLong(obj, "before")
        val success = obj.optBoolean("success", false)
        if (before != null) {
            val last = s.games.lastOrNull() ?: return false
            if (last.completedAt != before || s.phase != GameHistoryListPhase.Loaded) return false
            if (!success) {
                if (!s.loadingMore) return false
                failMore()
                return true
            }
            val have = s.games.map { it.gameId }.toHashSet()
            val page = parseGamesList(obj).filter { it.gameId !in have }
            cancelMore?.invoke(); cancelMore = null
            _state.update {
                it.copy(
                    loadingMore = false,
                    moreFailure = null,
                    games = it.games + page,
                    more = obj.optBoolean("more", false) && page.isNotEmpty(),
                )
            }
            return true
        }
        if (!success) {
            if (!listWaiting) return false
            failList()
            return true
        }
        if (!listWaiting && s.games.isNotEmpty()) return false
        listWaiting = false
        cancelList?.invoke(); cancelList = null
        val fresh = parseGamesList(obj)
        _state.update {
            it.copy(
                games = fresh,
                more = obj.optBoolean("more", false) && fresh.isNotEmpty(),
                phase = GameHistoryListPhase.Loaded,
            )
        }
        return true
    }

    private fun parseGamesList(obj: JSONObject): List<GameHistory.Game> {
        val arr = obj.optJSONArray("games") ?: return emptyList()
        val seen = HashSet<String>()
        return buildList {
            for (i in 0 until arr.length()) {
                val g = GameHistory.parseGame(arr.optJSONObject(i)) ?: continue
                if (seen.add(g.gameId)) add(g)
            }
        }
    }

    fun openDetail(gameId: String) {
        if (gameId in detailsWaiting) return
        requestDetail(gameId)
    }

    fun requestDetail(gameId: String) {
        val s = _state.value
        if (!s.isOpen || s.details.containsKey(gameId)) return
        _state.update { it.copy(detailFailures = it.detailFailures - gameId) }
        endDetail(gameId)
        if (!isReady()) {
            _state.update { it.copy(detailFailures = it.detailFailures + (gameId to OFFLINE_DETAIL)) }
            return
        }
        detailsWaiting.add(gameId)
        cancelDetail[gameId] = schedule(timeoutMs) {
            if (gameId in detailsWaiting) failDetail(gameId, DETAIL_FAILED)
        }
        sendDetail(gameId)
    }

    private fun endDetail(gameId: String) {
        detailsWaiting.removeAll { it == gameId }
        cancelDetail.remove(gameId)?.invoke()
    }

    private fun failDetail(gameId: String, message: String) {
        endDetail(gameId)
        _state.update { it.copy(detailFailures = it.detailFailures + (gameId to message)) }
    }

    fun applyDetailResponse(obj: JSONObject): Boolean {
        val s = _state.value
        if (!s.isOpen) return false
        val gameId = obj.optString("gameId").takeIf { it.isNotEmpty() } ?: return false
        if (s.details.containsKey(gameId)) return false
        val success = obj.optBoolean("success", false)
        if (success) {
            val detail = GameHistory.parseDetail(obj.optJSONObject("game"))
            if (detail != null && detail.game.gameId == gameId) {
                endDetail(gameId)
                _state.update {
                    it.copy(
                        detailFailures = it.detailFailures - gameId,
                        details = it.details + (gameId to detail),
                    )
                }
                return true
            }
        }
        if (gameId !in detailsWaiting) return false
        val gone = success || obj.optString("message") == GAME_NOT_FOUND
        failDetail(gameId, if (gone) DETAIL_GONE else DETAIL_FAILED)
        return true
    }

    fun applyServerError(obj: JSONObject): Boolean {
        return when (obj.optString("handler")) {
            SocketEvents.Client.GET_GAME_HISTORY -> {
                when {
                    listWaiting -> { failList(); true }
                    _state.value.loadingMore -> { failMore(); true }
                    else -> false
                }
            }
            SocketEvents.Client.GET_GAME_DETAIL -> {
                val id = detailsWaiting.lastOrNull() ?: return false
                failDetail(id, DETAIL_FAILED)
                true
            }
            else -> false
        }
    }

    companion object {
        const val LIST_FAILED = "Could not load your games. Try again."
        const val DETAIL_FAILED = "Could not load that game. Try again."
        const val DETAIL_GONE = "That game is no longer available."
        const val OFFLINE = "You're not connected. Your games load once you're back online."
        const val OFFLINE_DETAIL = "You're not connected. The game loads once you're back online."
        const val EMPTY = "No games here yet. Games you finish with four players are kept from now on."
        const val GAME_NOT_FOUND = "Game not found"
    }
}
