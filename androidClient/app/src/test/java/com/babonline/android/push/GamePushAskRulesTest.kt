package com.babonline.android.push

import com.babonline.android.store.PushUiState
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class GamePushAskRulesTest {

    private class FakeAskStorage(
        var due: Boolean = false,
        var answered: Boolean = false,
    ) : GamePushAskStorage {
        override fun loadNewGamePushAskDue(): Boolean = due
        override fun saveNewGamePushAskDue(due: Boolean) {
            this.due = due
        }
        override fun loadNewGamePushAskAnswered(): Boolean = answered
        override fun saveNewGamePushAskAnswered(answered: Boolean) {
            this.answered = answered
        }
    }

    @Test
    fun pureRulesHideUnlessDueUnansweredSwitchOffAvailableAndNotRefused() {
        assertFalse(
            "Not due -> hidden",
            GamePushAskRules.shows(due = false, answered = false, switchEnabled = false, isAvailable = true, permissionDenied = false),
        )
        assertFalse(
            "Due but answered -> hidden",
            GamePushAskRules.shows(due = true, answered = true, switchEnabled = false, isAvailable = true, permissionDenied = false),
        )
        assertFalse(
            "Due but switch on -> hidden",
            GamePushAskRules.shows(due = true, answered = false, switchEnabled = true, isAvailable = true, permissionDenied = false),
        )
        assertFalse(
            "Due but unavailable -> hidden",
            GamePushAskRules.shows(due = true, answered = false, switchEnabled = false, isAvailable = false, permissionDenied = false),
        )
        assertFalse(
            "Due but permission refused -> hidden",
            GamePushAskRules.shows(due = true, answered = false, switchEnabled = false, isAvailable = true, permissionDenied = true),
        )
        assertTrue(
            "All conditions met -> shown",
            GamePushAskRules.shows(due = true, answered = false, switchEnabled = false, isAvailable = true, permissionDenied = false),
        )
    }

    @Test
    fun resultsScreenMakesItDueAndPersistsAcrossRestart() = runTest {
        val storage = FakeAskStorage()
        val ctrl = GamePushAskController(scope = this, storage = storage, onTurnOnPush = {})
        ctrl.onPushStateChanged(PushUiState(isAvailable = true, enabled = false, permissionDenied = false))
        assertFalse(ctrl.shows.value)

        ctrl.onGameResultsShown()
        assertTrue(storage.due)
        assertTrue(ctrl.shows.value)

        // Restart with same storage -> still due and showing
        val restarted = GamePushAskController(scope = this, storage = storage, onTurnOnPush = {})
        restarted.onPushStateChanged(PushUiState(isAvailable = true, enabled = false, permissionDenied = false))
        assertTrue(restarted.isDue)
        assertTrue(restarted.shows.value)
    }

    @Test
    fun turnOnAndNotNowPersistAcrossRestartAndTurnOnDelegatesOnce() = runTest {
        // Not Now
        val notNowStorage = FakeAskStorage(due = true, answered = false)
        var turnOnCalls = 0
        val notNowCtrl = GamePushAskController(scope = this, storage = notNowStorage, onTurnOnPush = { turnOnCalls++ })
        notNowCtrl.onPushStateChanged(PushUiState(isAvailable = true, enabled = false))
        assertTrue(notNowCtrl.shows.value)

        notNowCtrl.onNotNow()
        assertEquals(0, turnOnCalls)
        assertTrue(notNowStorage.answered)
        assertFalse(notNowCtrl.shows.value)

        val notNowRestarted = GamePushAskController(scope = this, storage = notNowStorage, onTurnOnPush = { turnOnCalls++ })
        notNowRestarted.onPushStateChanged(PushUiState(isAvailable = true, enabled = false))
        assertFalse(notNowRestarted.shows.value)

        // Turn On (even if permission is later refused, card stays gone)
        val turnOnStorage = FakeAskStorage(due = true, answered = false)
        val turnOnCtrl = GamePushAskController(scope = this, storage = turnOnStorage, onTurnOnPush = { turnOnCalls++ })
        turnOnCtrl.onPushStateChanged(PushUiState(isAvailable = true, enabled = false))
        assertTrue(turnOnCtrl.shows.value)

        turnOnCtrl.onTurnOn()
        assertEquals(1, turnOnCalls)
        assertTrue(turnOnStorage.answered)
        assertFalse(turnOnCtrl.shows.value)

        // Simulating permission refusal leaves card hidden
        turnOnCtrl.onPushStateChanged(PushUiState(isAvailable = true, enabled = false, permissionDenied = true))
        assertFalse(turnOnCtrl.shows.value)

        // Restart with permission later allowed in OS settings -> still answered & hidden
        val turnOnRestarted = GamePushAskController(scope = this, storage = turnOnStorage, onTurnOnPush = { turnOnCalls++ })
        turnOnRestarted.onPushStateChanged(PushUiState(isAvailable = true, enabled = false, permissionDenied = false))
        assertFalse(turnOnRestarted.shows.value)
    }

    @Test
    fun switchOnAtLaunchAnswersItAndTurningOffLaterNeverBringsCardBack() = runTest {
        val storage = FakeAskStorage(due = false, answered = false)
        val ctrl = GamePushAskController(scope = this, storage = storage, onTurnOnPush = {})

        // Switch already on at launch
        ctrl.onPushStateChanged(PushUiState(isAvailable = true, enabled = true))
        assertTrue(storage.answered)
        assertTrue(ctrl.isAnswered)
        assertFalse(ctrl.shows.value)

        // Later user turns switch off in Settings and finishes a game -> card never returns
        ctrl.onPushStateChanged(PushUiState(isAvailable = true, enabled = false))
        ctrl.onGameResultsShown()
        assertFalse(ctrl.shows.value)

        // Restart with switch off -> still answered and hidden
        val restarted = GamePushAskController(scope = this, storage = storage, onTurnOnPush = {})
        restarted.onPushStateChanged(PushUiState(isAvailable = true, enabled = false))
        assertFalse(restarted.shows.value)
    }

    @Test
    fun turningSwitchOnInSettingsThenOffNeverShowsCard() = runTest {
        val storage = FakeAskStorage(due = false, answered = false)
        val ctrl = GamePushAskController(scope = this, storage = storage, onTurnOnPush = {})
        ctrl.onPushStateChanged(PushUiState(isAvailable = true, enabled = false))

        // Player opens Settings before ever being asked, turns switch on, then off
        ctrl.onPushStateChanged(PushUiState(isAvailable = true, enabled = true))
        assertTrue(storage.answered)
        ctrl.onPushStateChanged(PushUiState(isAvailable = true, enabled = false))

        // Even after a results screen or empty room wait, card never shows
        ctrl.onGameResultsShown()
        assertFalse(ctrl.shows.value)
    }

    @Test
    fun emptyRoomBecomesDueOnlyAfterThreeSecondsWithSessionReadyAndLobbiesCancelIt() = runTest {
        val storage = FakeAskStorage()
        val ctrl = GamePushAskController(scope = this, storage = storage, onTurnOnPush = {})
        ctrl.onPushStateChanged(PushUiState(isAvailable = true, enabled = false))

        // Empty room while session is NOT ready -> never becomes due
        ctrl.onMainRoomListObserved(inMainRoom = true, isSessionReady = false, isListEmpty = true)
        advanceTimeBy(5_000L)
        runCurrent()
        assertFalse(ctrl.isDue)
        assertFalse(ctrl.shows.value)

        // Session ready & empty, then a lobby arrives after 2 s -> cancels the 3 s wait
        ctrl.onMainRoomListObserved(inMainRoom = true, isSessionReady = true, isListEmpty = true)
        advanceTimeBy(2_000L)
        runCurrent()
        assertFalse(ctrl.isDue)

        ctrl.onMainRoomListObserved(inMainRoom = true, isSessionReady = true, isListEmpty = false)
        advanceTimeBy(5_000L)
        runCurrent()
        assertFalse("Lobbies arriving within 3 s must cancel the timer", ctrl.isDue)
        assertFalse(ctrl.shows.value)

        // Room becomes empty again -> timer restarts; 2.9 s is still not due, 3.0 s makes it due
        ctrl.onMainRoomListObserved(inMainRoom = true, isSessionReady = true, isListEmpty = true)
        advanceTimeBy(2_900L)
        runCurrent()
        assertFalse(ctrl.isDue)

        advanceTimeBy(150L)
        runCurrent()
        assertTrue(ctrl.isDue)
        assertTrue(storage.due)
        assertTrue(ctrl.shows.value)
    }
}
