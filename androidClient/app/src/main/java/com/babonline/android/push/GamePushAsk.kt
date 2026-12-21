package com.babonline.android.push

import com.babonline.android.store.PushUiState
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/** Per-device persistence for the one-time main-room game-notifications prompt. */
interface GamePushAskStorage {
    fun loadNewGamePushAskDue(): Boolean = false
    fun saveNewGamePushAskDue(due: Boolean) {}
    fun loadNewGamePushAskAnswered(): Boolean = false
    fun saveNewGamePushAskAnswered(answered: Boolean) {}
}

/** Shared copy and test tags for the one-time main-room game-notifications card. */
object GamePushAskCopy {
    const val TITLE = "Get a notification when someone starts a game?"
    const val DETAIL = "Only while you're not in BAB Online. You can change this in Settings."
    const val NOT_NOW = "Not Now"
    const val TURN_ON = "Turn On"
    const val SPOKEN = "$TITLE $DETAIL"

    const val TAG_CARD = "mainRoom.pushAsk"
    const val TAG_TURN_ON = "mainRoom.pushAsk.turnOn"
    const val TAG_NOT_NOW = "mainRoom.pushAsk.notNow"
}

/**
 * Pure decision rules for the one-time main-room game-notifications card
 * (mirrors iOS `GamePushAskRules` in `iOSClient/BABOnline/State/GamePushAsk.swift`).
 */
object GamePushAskRules {
    /** How long the main room's lists must stay empty while the session is ready before becoming due. */
    const val EMPTY_WAIT_MS: Long = 3_000L

    fun shows(
        due: Boolean,
        answered: Boolean,
        switchEnabled: Boolean,
        isAvailable: Boolean,
        permissionDenied: Boolean,
    ): Boolean = due && !answered && !switchEnabled && isAvailable && !permissionDenied
}

/**
 * Coordinates the one-time main-room game-notifications prompt:
 * - Becomes due (persisted) when a game's results screen shows or the main room's lists stay
 *   empty for [emptyWaitMs] (3 s) while the session is ready.
 * - Shows while due, unanswered, switch off, FCM available, and permission not known to be refused.
 * - Answered for good (persisted) by Turn On, Not Now, or the switch being on at any time
 *   (including at launch).
 */
class GamePushAskController(
    private val scope: CoroutineScope,
    private val storage: GamePushAskStorage,
    private val onTurnOnPush: () -> Unit,
    private val emptyWaitMs: Long = GamePushAskRules.EMPTY_WAIT_MS,
) {
    private var due: Boolean = storage.loadNewGamePushAskDue()
    private var answered: Boolean = storage.loadNewGamePushAskAnswered()
    private var pushState: PushUiState = PushUiState()
    private var emptyTimerJob: Job? = null

    private val _shows = MutableStateFlow(false)
    val shows: StateFlow<Boolean> = _shows.asStateFlow()

    val isDue: Boolean get() = due
    val isAnswered: Boolean get() = answered

    /** Mirrors [PushRegistrationController] state; the switch being on at any time answers the prompt for good. */
    fun onPushStateChanged(next: PushUiState) {
        pushState = next
        if (next.enabled) {
            markAnswered()
        } else {
            recompute()
        }
    }

    /** Called when `GameEndOverlay` shows: marks the prompt due for the next visit to the main room. */
    fun onGameResultsShown() {
        markDue()
    }

    /**
     * Called whenever the main room visibility, session readiness, or main room lists change.
     * Always restarts (or cancels) the 3-second wait so lists arriving shortly after entering
     * the main room cancel it cleanly.
     */
    fun onMainRoomListObserved(
        inMainRoom: Boolean,
        isSessionReady: Boolean,
        isListEmpty: Boolean,
    ) {
        emptyTimerJob?.cancel()
        emptyTimerJob = null
        if (due || answered || !inMainRoom || !isSessionReady || !isListEmpty) return
        emptyTimerJob = scope.launch {
            delay(emptyWaitMs)
            markDue()
        }
    }

    /** Turn On: marks answered for good, then delegates to the Settings switch's own enable flow. */
    fun onTurnOn() {
        markAnswered()
        onTurnOnPush()
    }

    /** Not Now: marks answered for good without sending or asking anything else. */
    fun onNotNow() {
        markAnswered()
    }

    private fun markDue() {
        emptyTimerJob?.cancel()
        emptyTimerJob = null
        if (!due) {
            due = true
            storage.saveNewGamePushAskDue(true)
        }
        recompute()
    }

    private fun markAnswered() {
        emptyTimerJob?.cancel()
        emptyTimerJob = null
        if (!answered) {
            answered = true
            storage.saveNewGamePushAskAnswered(true)
        }
        recompute()
    }

    private fun recompute() {
        _shows.value = GamePushAskRules.shows(
            due = due,
            answered = answered,
            switchEnabled = pushState.enabled,
            isAvailable = pushState.isAvailable,
            permissionDenied = pushState.permissionDenied,
        )
    }
}
