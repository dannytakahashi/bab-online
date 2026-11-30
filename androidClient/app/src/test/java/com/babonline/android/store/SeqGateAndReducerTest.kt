package com.babonline.android.store

import com.babonline.android.model.*
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SeqGateAndReducerTest {
    @Test
    fun seqGateInOrderDropAndGapReplay() {
        val gate = SeqGate<String>()
        assertEquals(SeqDecision.Apply, gate.classifyAndRecord(SequencedEnvelope("gameStart", 10, "a")))
        assertEquals(10, gate.lastSeq)
        assertEquals(SeqDecision.Apply, gate.classifyAndRecord(SequencedEnvelope("updateTurn", 11, "b")))
        assertEquals(11, gate.lastSeq)
        // Duplicate / stale dropped
        assertEquals(SeqDecision.Drop, gate.classifyAndRecord(SequencedEnvelope("updateTurn", 11, "dup")))
        assertEquals(SeqDecision.Drop, gate.classifyAndRecord(SequencedEnvelope("gameStart", 9, "old")))
        // Unsequenced always applies
        assertEquals(SeqDecision.Apply, gate.classifyAndRecord(SequencedEnvelope("bidClock", null, "clock")))

        // Gap at 13 triggers ONE resync request; 14 buffers without second request
        val gap1 = gate.classifyAndRecord(SequencedEnvelope("bidReceived", 13, "c"))
        assertTrue(gap1 is SeqDecision.Gap && gap1.requestResync && gap1.requestId == "gap-1")
        val gap2 = gate.classifyAndRecord(SequencedEnvelope("bidReceived", 14, "d"))
        assertTrue(gap2 is SeqDecision.Gap && !gap2.requestResync && gap2.requestId == null)
        assertEquals(2, gate.bufferedCount)

        // Snapshot at seq=13 replays only seq=14
        val replay = gate.onSnapshotApplied(13)
        assertEquals(13, gate.lastSeq)
        assertNull(gate.inFlightResyncId)
        assertEquals(listOf(14), replay.map { it.seq })
    }

    @Test
    fun reducerHandlesFullTrickAndOverTrumpCue() {
        val trump = Card(Suit.SPADES, Rank.SEVEN)
        val start = TableReducer.onGameStart(
            state = TableState(),
            gameId = "g1",
            hand = listOf(Card(Suit.HEARTS, Rank.KING), Card(Suit.SPADES, Rank.NINE)),
            trump = trump,
            score1 = 0,
            score2 = 0,
            dealer = 4,
            position = 1,
            currentHand = 12,
            hsiByPosition = mapOf(1 to 105.0),
            playerInfo = (1..4).map { SeatInfo(it, "p$it", ownerUsername = "p$it") },
            gybScores = null,
            shoulder = null,
        )
        assertEquals(12, start.state.handSize)
        assertEquals(1, start.state.handNo)
        assertEquals(CardBackColor.RED, CardBackColor.forHandNumber(start.state.handNo))
        assertTrue(start.cues.any { it is TableCue.DealSound })
        assertTrue(start.cues.any { it is TableCue.TurnOpened })

        val doneBid = TableReducer.onDoneBidding(
            state = start.state,
            bids = listOf("2", "2", "2", "2"),
            lead = 1,
            teamBids = TeamPair(4, 4),
            mults = TeamPair(1, 1),
            gybForbidden = null,
        ).state

        val p1 = TableReducer.onCardPlayed(doneBid, Card(Suit.HEARTS, Rank.KING), 1, trumpBroken = false).state
        val p2 = TableReducer.onCardPlayed(p1, Card(Suit.SPADES, Rank.FIVE), 2, trumpBroken = true).state
        val p3Res = TableReducer.onCardPlayed(p2, Card(Suit.SPADES, Rank.NINE), 3, trumpBroken = true)
        assertTrue("Expected over-trump visual effect", p3Res.state.effects.any { it is TableVisualEffect.OverTrump })
        assertTrue(
            "Expected over-trump sound cue",
            p3Res.cues.any { it is TableCue.CardPlayedSound && it.overTrump }
        )

        val trickEnd = TableReducer.onTrickComplete(p3Res.state, winner = 3)
        assertEquals(1, trickEnd.state.tricks.team1)
        assertTrue(trickEnd.cues.any { it is TableCue.TrickWonSound && it.isOurs })
    }

    @Test
    fun restoreRoutePriorityOrderMatchesSpec() {
        val activeGame = RestoreRoute.compute(
            activeGameId = "g1",
            activeTournamentId = "t1",
            currentScreen = AppScreen.GAME_LOBBY,
            table = TableState(),
            lobby = LobbyState(lobbyId = "l1"),
            tournament = TournamentState(tournamentId = "t2"),
        )
        assertEquals(RestoreDestination.RejoinGame("g1"), activeGame)

        val activeTourn = RestoreRoute.compute(
            activeGameId = null,
            activeTournamentId = "t1",
            currentScreen = AppScreen.GAME_LOBBY,
            table = TableState(),
            lobby = LobbyState(lobbyId = "l1"),
            tournament = TournamentState(),
        )
        assertEquals(RestoreDestination.RejoinTournament("t1"), activeTourn)

        val respectate = RestoreRoute.compute(
            activeGameId = null,
            activeTournamentId = null,
            currentScreen = AppScreen.GAME,
            table = TableState(gameId = "g9", viewerRole = "spectator", phase = GamePhase.PLAYING),
            lobby = LobbyState(),
            tournament = TournamentState(),
        )
        assertEquals(RestoreDestination.RespectateCasualGame("g9"), respectate)

        val lobbyRejoin = RestoreRoute.compute(
            activeGameId = null,
            activeTournamentId = null,
            currentScreen = AppScreen.GAME_LOBBY,
            table = TableState(),
            lobby = LobbyState(lobbyId = "l7"),
            tournament = TournamentState(),
        )
        assertEquals(RestoreDestination.RejoinGameLobby("l7"), lobbyRejoin)
    }

    @Test
    fun leaveOutcomeMatchesTableState() {
        val soloTable = TableState(
            myPosition = 1,
            seats = mapOf(
                1 to SeatInfo(1, "me", ownerUsername = "me", controller = "human"),
                2 to SeatInfo(2, "Mary", isBot = true, isNativeBot = true, controller = "bot"),
            ),
        )
        val solo = LeaveOutcomeCalculator.compute(soloTable, "me")
        assertTrue(solo.isDestructive)
        assertTrue(solo.message.contains("ends the game"))

        val specTable = TableState(viewerRole = "spectator")
        val spec = LeaveOutcomeCalculator.compute(specTable, "me")
        assertFalse(spec.isDestructive)
        assertEquals("Stop Watching?", spec.title)
    }
}
