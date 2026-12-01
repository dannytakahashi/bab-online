package com.babonline.android.store

import com.babonline.android.model.*
import com.babonline.android.util.ChatTimestamps
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.Locale

class AssistRulesAndTimestampsTest {

    @Test
    fun assistFooterMatchesAllParityCases() {
        val base = AssistHint(
            source = "help",
            kind = "bid",
            turnKey = "1|BIDDING|1|0|0",
            headline = "Bid 3",
            uses = 2,
            freeUses = 3,
            counted = true,
        )
        assertEquals(
            "What our strongest bot would play \u00b7 Help 2 of 3 free",
            AssistRules.footer(base),
        )

        val fourth = base.copy(uses = 4, assisted = true, counted = true)
        assertEquals(
            "What our strongest bot would play \u00b7 Help 4: this game counts as bot-assisted for you",
            AssistRules.footer(fourth),
        )

        val reasked = base.copy(uses = 2, counted = false)
        assertEquals(
            "What our strongest bot would play \u00b7 Asked again this turn: not counted",
            AssistRules.footer(reasked),
        )

        val forced = base.copy(kind = "card", confidence = "only", counted = false)
        assertEquals("Not counted", AssistRules.footer(forced))

        val quick = base.copy(confidence = "quick", uses = 1, counted = true)
        assertEquals(
            "Quick suggestion: rules only, the server is busy. \u00b7 Help 1 of 3 free",
            AssistRules.footer(quick),
        )

        val unlimited = base.copy(unlimited = true, uses = 5)
        assertEquals("What our strongest bot would play", AssistRules.footer(unlimited))

        val status = base.copy(kind = "status", headline = "It's Bob's turn.")
        assertNull(AssistRules.footer(status))
    }

    @Test
    fun helpCommandDescriptionWarnsAtAndPastLimit() {
        assertEquals(
            "Ask a bot for advice (2 of 3 free used)",
            AssistRules.helpDescription(AssistState(uses = 2, freeUses = 3), freeHelpGame = false),
        )
        assertEquals(
            "Ask a bot for advice (the next one makes this game bot-assisted)",
            AssistRules.helpDescription(AssistState(uses = 3, freeUses = 3), freeHelpGame = false),
        )
        assertEquals(
            "Ask a bot for advice (this game is bot-assisted for you)",
            AssistRules.helpDescription(AssistState(uses = 4, freeUses = 3, assisted = true), freeHelpGame = false),
        )
        assertEquals(
            "Ask a bot for advice",
            AssistRules.helpDescription(AssistState(uses = 4, freeUses = 3), freeHelpGame = true),
        )
    }

    @Test
    fun turnKeyLivenessRejectsStaleHintsAndStatusClearsOnTurnChange() {
        val table = TableState(
            gameId = "g1",
            phase = GamePhase.BIDDING,
            viewerRole = "seat",
            myPosition = 1,
            currentTurn = 1,
            bidsByPosition = mapOf(2 to "3"),
            seats = mapOf(
                1 to SeatInfo(1, "ann", askedHelp = true),
                2 to SeatInfo(2, "bob", askedHelp = true),
            ),
        )
        val liveBid = AssistHint(source = "help", kind = "bid", turnKey = "1|BIDDING|1|1|0", headline = "Bid 4")
        val staleBid = AssistHint(source = "help", kind = "bid", turnKey = "1|BIDDING|1|0|0", headline = "Bid 2")
        val statusHint = AssistHint(source = "help", kind = "status", turnKey = "", headline = "Nothing to suggest")

        assertTrue(AssistRules.isLive(liveBid, table))
        assertFalse(AssistRules.isLive(staleBid, table))

        // On updateTurn to seat 2: status hint clears and seat 1's askedHelp clears
        val next = TableReducer.onUpdateTurn(table.copy(activeHint = statusHint), currentTurn = 2).state
        assertNull(next.activeHint)
        assertFalse(next.seats[1]!!.askedHelp)
        assertTrue(next.seats[2]!!.askedHelp)
    }

    @Test
    fun boreBidUpdatesLiveMultsDuringBidding() {
        val table = TableState(
            gameId = "g1",
            mode = GameMode.CLASSIC,
            phase = GamePhase.BIDDING,
            seats = (1..4).associateWith { SeatInfo(it, "p$it") },
        )
        val afterBore = TableReducer.onBidReceived(table, position = 2, bid = "B", bidArray = null).state
        assertEquals(1, afterBore.mults.team1)
        assertEquals(2, afterBore.mults.team2)

        val after2B = TableReducer.onBidReceived(afterBore, position = 3, bid = "2B", bidArray = null).state
        assertEquals(4, after2B.mults.team1)
        assertEquals(2, after2B.mults.team2)
    }

    @Test
    fun chatTimestampsDividerAnd12hVs24hFormatting() {
        val zone = ZoneId.of("America/Los_Angeles")
        val now = LocalDateTime.of(2026, 11, 30, 15, 0).atZone(zone).toInstant().toEpochMilli()
        val tToday = LocalDateTime.of(2026, 11, 30, 14, 15).atZone(zone).toInstant().toEpochMilli()
        val tTodayClose = tToday + 5 * 60_000L
        val tTodayLater = tToday + 25 * 60_000L
        val tYesterday = LocalDateTime.of(2026, 11, 29, 21, 3).atZone(zone).toInstant().toEpochMilli()
        val tOlder = LocalDateTime.of(2026, 11, 3, 16, 10).atZone(zone).toInstant().toEpochMilli()

        assertEquals(setOf(0, 2), ChatTimestamps.dividerIndices(listOf(tToday, tTodayClose, tTodayLater)))
        assertEquals("Today 2:15 PM", ChatTimestamps.label(tToday, nowMs = now, is24Hour = false, locale = Locale.US, zoneId = zone))
        assertEquals("Today 14:15", ChatTimestamps.label(tToday, nowMs = now, is24Hour = true, locale = Locale.US, zoneId = zone))
        assertEquals("Yesterday 9:03 PM", ChatTimestamps.label(tYesterday, nowMs = now, is24Hour = false, locale = Locale.US, zoneId = zone))
        assertEquals("Yesterday 21:03", ChatTimestamps.label(tYesterday, nowMs = now, is24Hour = true, locale = Locale.US, zoneId = zone))
        assertEquals("Nov 3, 16:10", ChatTimestamps.label(tOlder, nowMs = now, is24Hour = true, locale = Locale.US, zoneId = zone))
    }
}
