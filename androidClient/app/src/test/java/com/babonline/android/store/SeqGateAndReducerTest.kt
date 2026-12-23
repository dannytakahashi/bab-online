package com.babonline.android.store

import com.babonline.android.model.*
import com.babonline.android.ui.game.lastTrickEntriesInPlayOrder
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.ZoneOffset
import java.util.Locale

class SeqGateAndReducerTest {
    @Test
    fun seqGateInOrderDropGapReplayAndSecondGap() {
        val gate = SeqGate<String>()
        assertEquals(SeqDecision.Apply, gate.classifyAndRecord(SequencedEnvelope("gameStart", 10, "a")))
        assertEquals(10, gate.lastSeq)
        assertEquals(SeqDecision.Apply, gate.classifyAndRecord(SequencedEnvelope("updateTurn", 11, "b")))
        assertEquals(11, gate.lastSeq)
        assertEquals(SeqDecision.Drop, gate.classifyAndRecord(SequencedEnvelope("updateTurn", 11, "dup")))
        assertEquals(SeqDecision.Drop, gate.classifyAndRecord(SequencedEnvelope("gameStart", 9, "old")))
        assertEquals(SeqDecision.Apply, gate.classifyAndRecord(SequencedEnvelope("bidClock", null, "clock")))

        // Buffer 12 and 14 (missing 13), snapshot arrives at 11 -> 12 applies, 14 requests a second resync!
        val g1 = gate.classifyAndRecord(SequencedEnvelope("bidReceived", 13, "c"))
        assertTrue(g1 is SeqDecision.Gap && g1.requestResync && g1.requestId == "gap-1")
        val g2 = gate.classifyAndRecord(SequencedEnvelope("bidReceived", 15, "d"))
        assertTrue(g2 is SeqDecision.Gap && !g2.requestResync)

        val replay = gate.onSnapshotApplied(12)
        assertEquals(listOf(13, 15), replay.map { it.seq })
        assertEquals(SeqDecision.Apply, gate.classifyAndRecord(replay[0]))
        val secondGap = gate.classifyAndRecord(replay[1])
        assertTrue("Second gap during replay must request resync", secondGap is SeqDecision.Gap && secondGap.requestResync)
    }

    @Test
    fun seqGateFlushOnFailureAppliesBufferedEventsOneByOne() {
        val gate = SeqGate<String>()
        assertEquals(SeqDecision.Apply, gate.classifyAndRecord(SequencedEnvelope("gameStart", 10, "a")))
        gate.classifyAndRecord(SequencedEnvelope("updateTurn", 12, "b"))
        gate.classifyAndRecord(SequencedEnvelope("cardPlayed", 13, "c"))
        assertEquals(2, gate.bufferedCount)

        // Snapshot request failed: flush MUST NOT pre-advance lastSeq or drop buffered events
        val flushed = gate.flushBufferedOnFailure()
        assertEquals(listOf(12, 13), flushed.map { it.seq })
        assertEquals(10, gate.lastSeq)
        assertNull(gate.inFlightResyncId)

        val applied = mutableListOf<String>()
        for (env in flushed) {
            if (gate.acceptFlushed(env)) {
                applied.add(env.payload)
            }
        }
        assertEquals(listOf("b", "c"), applied)
        assertEquals(13, gate.lastSeq)
        // Duplicate of already-flushed seq is skipped
        assertFalse(gate.acceptFlushed(SequencedEnvelope("cardPlayed", 13, "dup")))
    }

    @Test
    fun reducerHandlesFull4SeatTrickLiveLogsTurnClearAndUnreadBadge() {
        val trump = Card(Suit.SPADES, Rank.SEVEN)
        val seats = listOf(
            SeatInfo(1, "ann", ownerUsername = "ann"),
            SeatInfo(2, "🤖 Mary", ownerUsername = "bo", controller = "lazyBot", isBot = true, isLazy = true, presence = "away"),
            SeatInfo(3, "cat", ownerUsername = "cat"),
            SeatInfo(4, "dan", ownerUsername = "dan"),
        )
        // Away lazyBot must NOT appear disconnected
        assertFalse("lazyBot with away presence is not disconnected", seats[1].isDisconnected)
        assertEquals("bo", seats[1].ownerName)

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
            playerInfo = seats,
            gybScores = null,
            shoulder = null,
        )
        assertTrue(start.state.log.any { it.message.contains("Hand 12") && it.message.contains("Trump:") })

        val afterBid = TableReducer.onBidReceived(start.state, position = 2, bid = "3", bidArray = null).state
        assertTrue("Live bid log uses ownerName", afterBid.log.any { it.message == "bo bid 3" })

        val doneBid = TableReducer.onDoneBidding(
            state = afterBid,
            bids = listOf("2", "3", "2", "1"),
            lead = 2,
            teamBids = TeamPair(4, 4),
            mults = TeamPair(1, 1),
            gybForbidden = null,
        ).state
        assertTrue("Live bidding complete log written", doneBid.log.any { it.message.startsWith("Bidding complete") && it.message.contains("ann/cat") })

        // Play 4 full cards where seat 1 plays 4th (last)
        val p2 = TableReducer.onCardPlayed(doneBid, Card(Suit.HEARTS, Rank.TEN), 2, trumpBroken = false).state
        val p3 = TableReducer.onCardPlayed(p2, Card(Suit.SPADES, Rank.FIVE), 3, trumpBroken = true).state
        val p4Res = TableReducer.onCardPlayed(p3, Card(Suit.SPADES, Rank.EIGHT), 4, trumpBroken = true)
        assertTrue("Expected over-trump visual effect", p4Res.state.effects.any { it is TableVisualEffect.OverTrump })
        val turnToMe = TableReducer.onUpdateTurn(p4Res.state, currentTurn = 1).state
        assertTrue("My turn before playing 4th card", turnToMe.myTurnToPlay)

        val p1Res = TableReducer.onCardPlayed(turnToMe, Card(Suit.SPADES, Rank.NINE), 1, trumpBroken = true)
        assertEquals(SnapshotStage.TRICK_RESOLVING, p1Res.state.stage)
        assertNull("currentTurn clears on 4th card during TRICK_RESOLVING", p1Res.state.currentTurn)
        assertFalse("myTurnToPlay is false during TRICK_RESOLVING", p1Res.state.myTurnToPlay)

        val trickEnd = TableReducer.onTrickComplete(p1Res.state, winner = 1)
        assertEquals(1, trickEnd.state.tricks.team1)
        assertTrue(trickEnd.cues.any { it is TableCue.TrickWonSound && it.isOurs })
        assertTrue("Live trick log written", trickEnd.state.log.any { it.message.contains("ann won the trick") })

        // Winning the trick after playing 4th must still fire TurnOpened on updateTurn(1)
        val nextLead = TableReducer.onUpdateTurn(trickEnd.state, currentTurn = 1)
        assertTrue("TurnOpened fires for lead after winning 4th-card trick", nextLead.cues.any { it is TableCue.TurnOpened })

        // Rainbow + handComplete live logs
        val rb = TableReducer.onRainbow(nextLead.state, position = 1).state
        assertTrue(rb.log.any { it.message.contains("rainbow") })
        val handEnd = TableReducer.onHandComplete(
            state = rb,
            score = TeamPair(50, -40),
            team1Tricks = 6,
            team2Tricks = 6,
            gybScores = null,
            gybMade = null,
            scorecardRow = null,
        ).state
        assertTrue(handEnd.log.any { it.message == "--- HAND COMPLETE ---" })
        assertTrue(handEnd.log.any { it.message.contains("ann/cat") && it.message.contains("→ 50") })

        // Unread badge counts ONLY other players' chat (not system log lines, own chat or a bot's)
        assertEquals(0, handEnd.unreadLogCount)
        val sysEntry = TableReducer.onGameLogEntry(handEnd, "Redealing…", "system", null, null, null, logOpen = false).state
        assertEquals(0, sysEntry.unreadLogCount)
        val ownChat = TableReducer.onChatMessage(sysEntry, 1, "ann", "hi", isSpectator = false, logOpen = false, myUsername = "ann").state
        assertEquals(0, ownChat.unreadLogCount)
        val otherChat = TableReducer.onChatMessage(ownChat, 3, "cat", "hey!", isSpectator = false, logOpen = false, myUsername = "ann").state
        assertEquals(1, otherChat.unreadLogCount)
        val botChat = TableReducer.onChatMessage(otherChat, 2, "🤖 Zach", "you sandbaggers", isSpectator = false, logOpen = false, myUsername = "ann").state
        assertEquals(1, botChat.unreadLogCount)
        assertEquals("you sandbaggers", botChat.log.last().message)
        assertTrue(botChat.chatBubbles.any { it.message == "you sandbaggers" })
    }

    @Test
    fun lastTrickAttributesCardsInPlayOrderFromLead() {
        val cards = listOf(
            Card(Suit.HEARTS, Rank.ACE),   // seat 3 led
            Card(Suit.HEARTS, Rank.KING),  // seat 4
            Card(Suit.HEARTS, Rank.TWO),   // seat 1
            Card(Suit.HEARTS, Rank.THREE), // seat 2
        )
        val trick = SnapshotTrickHistoryEntry(winner = 3, lead = 3, cards = cards)
        val mapped = lastTrickEntriesInPlayOrder(trick, seatCount = 4)
        assertEquals(listOf(3, 4, 1, 2), mapped.map { it.first })
        assertEquals(Rank.ACE, mapped[0].second.rank)
        assertEquals(Rank.TWO, mapped[2].second.rank)

        val gybTrick = SnapshotTrickHistoryEntry(winner = 1, lead = 2, cards = cards.take(3))
        assertEquals(listOf(2, 3, 1), lastTrickEntriesInPlayOrder(gybTrick, seatCount = 3).map { it.first })
    }

    @Test
    fun leaveOutcomeMatchesIosRulesForDrawSoloLazyTournamentAndEnded() {
        // Partial seats (during draw) -> botFinishes, never "only player"
        val partialDraw = TableState(
            myPosition = 1,
            seats = mapOf(
                1 to SeatInfo(1, "me", ownerUsername = "me", controller = "human"),
                2 to SeatInfo(2, "Mary", isBot = true, isNativeBot = true, controller = "bot"),
            ),
        )
        assertEquals(LeaveKind.BOT_FINISHES, LeaveOutcomeCalculator.compute(partialDraw, "me").kind)

        // Full 4-seat solo with 3 native bots -> endsGame
        val solo4 = TableState(
            myPosition = 1,
            seats = mapOf(
                1 to SeatInfo(1, "me", ownerUsername = "me", controller = "human"),
                2 to SeatInfo(2, "Mary", isBot = true, isNativeBot = true, controller = "bot"),
                3 to SeatInfo(3, "Danny", isBot = true, isNativeBot = true, controller = "bot"),
                4 to SeatInfo(4, "Mike", isBot = true, isNativeBot = true, controller = "bot"),
            ),
        )
        val soloOut = LeaveOutcomeCalculator.compute(solo4, "me")
        assertEquals(LeaveKind.ENDS_GAME, soloOut.kind)
        assertTrue(soloOut.message.contains("ends the game"))

        // Tournament solo -> endsTournamentTable with "You stay in the tournament."
        val tournSolo = LeaveOutcomeCalculator.compute(solo4.copy(tournamentId = "t1"), "me")
        assertEquals(LeaveKind.ENDS_TOURNAMENT_TABLE, tournSolo.kind)
        assertTrue(tournSolo.message.contains("You stay in the tournament."))

        // Only other human is lazyBot (away) -> UNSURE until verified
        val lazyPartner = solo4.copy(
            seats = solo4.seats + (3 to SeatInfo(3, "🤖 Bot", ownerUsername = "bo", controller = "lazyBot", presence = "away")),
        )
        assertEquals(LeaveKind.UNSURE, LeaveOutcomeCalculator.compute(lazyPartner, "me", verified = false).kind)
        assertEquals(LeaveKind.BOT_FINISHES, LeaveOutcomeCalculator.compute(lazyPartner, "me", verified = true).kind)

        // Ended game -> non-destructive
        val ended = LeaveOutcomeCalculator.compute(solo4.copy(phase = GamePhase.ENDED), "me")
        assertFalse(ended.isDestructive)
    }

    @Test
    fun restartNoticeAndNoticeTextMatchServerAndIos() {
        val tracker = RestartNoticeTracker()
        val place = RestartNoticeTracker.placeFor(
            screen = AppScreen.GAME,
            isPureSpectator = false,
            phase = GamePhase.PLAYING,
            inTournament = false,
        )
        assertEquals(RestartNoticeTracker.Place.SEAT, place)
        tracker.shutdown(place, nowElapsedMs = 1_000L)
        val lostMsg = tracker.lost(nowElapsedMs = 5_000L)
        assertNotNull(lostMsg)
        assertTrue(lostMsg!!.contains("won't count toward your stats"))
        assertNull("Message only fires once", tracker.lost(nowElapsedMs = 6_000L))

        // survived() is ignored while awaitingReconnect (dying server traffic, `state-5`), then clears after reconnect
        tracker.shutdown(RestartNoticeTracker.Place.LOBBY, nowElapsedMs = 10_000L)
        tracker.survived()
        assertTrue("Dying-server traffic before reconnect must not clear notice", tracker.isPending)
        tracker.onReconnected()
        tracker.survived()
        assertNull(tracker.lost(nowElapsedMs = 12_000L))

        // NoticeText masks Joi developer text and formats info rejections
        val joi = NoticeText.serverError(JSONObject().put("code", "validation").put("message", "\"foo\" must be a string"))
        assertEquals(NoticeText.NOT_ACCEPTED, joi.message)
        assertTrue(joi.isError)

        val chatLong = NoticeText.serverError(JSONObject().put("code", "validation").put("handler", "chatMessage"))
        assertEquals(NoticeText.CHAT_TOO_LONG, chatLong.message)

        val fullTable = NoticeText.serverError(
            JSONObject().put("code", "refused").put("handler", "playerReady").put("message", "The table is full \u2014 you'll watch this game")
        )
        assertFalse("Full table notice is info, not error", fullTable.isError)

        assertNull("Tournament cancelled abort suppressed", NoticeText.abortText("Tournament cancelled"))
        val resetNotice = NoticeText.passwordResetText(
            JSONObject().put("by", "link").put("at", "2026-11-14T15:00:00.000Z"),
            locale = Locale.US,
            zoneId = ZoneOffset.UTC,
        )
        assertEquals("Your password was reset with a reset link on Nov 14. If that wasn't you, tell an admin.", resetNotice)
    }

    @Test
    fun gybHandCompleteIncludesForbiddenBidAndReducerLifecycleEventsWork() {
        // Draw -> YouDrew -> PlayerDrew -> TeamsAnnounced -> PositionUpdate -> DestroyHands -> GameEnd (#28)
        var st = TableReducer.onStartDraw(TableState(gameId = "g-draw"), plannedTeams = null, isRotate = false).state
        assertEquals(GamePhase.DRAWING, st.phase)
        st = TableReducer.onYouDrew(st, Card(Suit.SPADES, Rank.ACE), drawOrder = 0).state
        assertTrue(st.draw.myCard == Card(Suit.SPADES, Rank.ACE))
        st = TableReducer.onPlayerDrew(st, "Bob", Card(Suit.HEARTS, Rank.KING), drawOrder = 1).state
        assertEquals(1, st.draw.drawn.size)
        st = TableReducer.onTeamsAnnounced(st, listOf("Ann", "Cara"), listOf("Bob", "Dan"), nowMs = 1_000L).state
        assertEquals(listOf("Ann", "Cara"), st.draw.announcedTeam1)
        st = TableReducer.onPositionUpdate(
            st,
            listOf(
                SeatInfo(1, "Ann"),
                SeatInfo(2, "Bob"),
                SeatInfo(3, "Cara"),
                SeatInfo(4, "Dan"),
            ),
            myUsername = "Ann",
        ).state
        assertEquals(1, st.myPosition)
        assertEquals(4, st.seats.size)
        st = TableReducer.onDestroyHands(st).state
        assertTrue(st.hand.isEmpty())
        st = TableReducer.onGameEnd(
            st,
            GameEndData(score = TeamPair(120, 80)),
        ).state
        assertEquals(GamePhase.ENDED, st.phase)
        assertEquals(120, st.gameEnd?.score?.team1)

        // GYB live hand-complete log includes "(Forbidden Bid)" (`state-6`)
        val gybState = TableState(
            gameId = "g-gyb",
            mode = GameMode.GYB,
            phase = GamePhase.PLAYING,
            stage = SnapshotStage.PLAYING,
            myPosition = 1,
            gybScores = listOf(10, 5, 13),
            gybForbidden = ForbiddenBidInfo(position = 3, bid = 2),
            bidsByPosition = mapOf(1 to "2", 2 to "1", 3 to "3"),
            seats = mapOf(
                1 to SeatInfo(1, "ann", bid = "2", tricksWon = 2),
                2 to SeatInfo(2, "bob", bid = "1", tricksWon = 1),
                3 to SeatInfo(3, "cat", bid = "3", tricksWon = 2),
            ),
        )
        val afterGyb = TableReducer.onHandComplete(
            state = gybState,
            score = TeamPair(),
            team1Tricks = 0,
            team2Tricks = 0,
            gybScores = listOf(22, 16, 14),
            gybMade = listOf(2, 2, 1),
            scorecardRow = null,
        ).state
        val catLine = afterGyb.log.last().message
        assertEquals("cat: Bid 3, Won 2 (Forbidden Bid), +1 → 14", catLine)
    }

    @Test
    fun pendingBidKeepsBidSheetVisibleWithoutFlashAndWatchedTipsClearOnMoveOrSwitch() {
        // Pending bid keeps showMyBidSheet = true while preventing double-submit (`table-3`)
        var st = TableState(
            gameId = "g-bid",
            phase = GamePhase.BIDDING,
            stage = SnapshotStage.BIDDING,
            myPosition = 1,
            currentTurn = 1,
            bidsByPosition = mapOf(1 to null, 2 to null, 3 to null, 4 to null),
            seats = mapOf(1 to SeatInfo(1, "Ann"), 2 to SeatInfo(2, "Bob")),
        )
        assertTrue(st.myTurnToBid)
        assertTrue(st.showMyBidSheet)

        st = st.copy(pending = PendingSubmission("bid-1", "bid", bid = "3", dealSeq = 1, trickNo = 0))
        assertFalse("Pending bid blocks duplicate submit", st.myTurnToBid)
        assertTrue("Pending bid keeps BidOverlay visible with spinner", st.showMyBidSheet)

        // When BID_RECEIVED lands before UPDATE_TURN, bidsByPosition[1] != null so sheet does NOT flash back!
        st = TableReducer.onBidReceived(st, position = 1, bid = "3", bidArray = listOf("3", null, null, null)).state
        assertNull(st.pending)
        assertFalse(st.myTurnToBid)
        assertFalse("Bid sheet must not flash back before updateTurn", st.showMyBidSheet)

        // Watched player's mirrored tip clears on watched bid/play AND on seat switch (`table-5` / #40)
        val hint = AssistHint(source = "help", kind = "card", headline = "Play A♠", watchedPosition = 2)
        val tip = AssistHint(source = "tutorial", kind = "tip", headline = "Follow suit", watchedPosition = 2)
        val spec = TableState(
            gameId = "g-spec",
            viewerRole = "spectator",
            phase = GamePhase.BIDDING,
            stage = SnapshotStage.BIDDING,
            shoulderPosition = 2,
            seats = mapOf(1 to SeatInfo(1, "Ann"), 2 to SeatInfo(2, "Bob")),
            activeHint = hint,
            activeTip = tip,
        )
        val afterWatchedBid = TableReducer.onBidReceived(spec, position = 2, bid = "2", bidArray = listOf(null, "2", null, null)).state
        assertNull("Watched hint clears on watched bid", afterWatchedBid.activeHint)
        assertNull("Watched tip clears on watched bid", afterWatchedBid.activeTip)

        // Switching watched seat (or returning to Table view: shoulder = null) clears BOTH hint and tip
        val snapTableView = TableSnapshot(
            v = 2,
            gameId = "g-spec",
            seq = 10,
            stage = "PLAYING",
            viewer = SnapshotViewer(role = "spectator", shoulder = null),
            seats = listOf(SnapshotSeat(1, "Ann"), SnapshotSeat(2, "Bob")),
        )
        val afterSwitch = TableReducer.applySnapshot(spec, snapTableView).state
        assertNull(afterSwitch.activeHint)
        assertNull(afterSwitch.activeTip)

        // Unicode-safe shortDisplayName preserves bot names without cutting surrogate pairs (`table-4`)
        assertEquals("\uD83E\uDD16Mar", com.babonline.android.ui.game.shortDisplayName("\uD83E\uDD16 Mary", 3))
        assertEquals("\uD83E\uDD16Sha", com.babonline.android.ui.game.shortDisplayName("\uD83E\uDD16 Sharon", 3))
        assertEquals("Joe", com.babonline.android.ui.game.shortDisplayName("Joe", 3))
    }
}
