package com.babonline.android.contract

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Verifies bi-directional contract alignment with `contract/events.schema.json`:
 * - Every C2S/S2C constant in `SocketEvents` exists in the contract schema.
 * - `SEQ_EVENTS` equals the exact set of `seq: true` S2C events in the contract schema.
 * - `CLIENT_CAPS` advertises all 16 supported capabilities.
 */
class ContractAlignmentTest {
    private companion object {
        // Wire events from `push/new-game-contract` while that branch merges into main in parallel.
        val PENDING_CONTRACT_C2S = setOf(SocketEvents.Client.SET_PUSH_DEVICE)
        val PENDING_CONTRACT_S2C = setOf(SocketEvents.Server.PUSH_DEVICE)
    }
    private fun locateSchema(): File {
        val candidates = listOf(
            File("../contract/events.schema.json"),
            File("../../contract/events.schema.json"),
            File("../../../contract/events.schema.json"),
        )
        return candidates.firstOrNull { it.exists() }
            ?: error("Could not locate contract/events.schema.json")
    }

    @Test
    fun allClientAndServerEventNamesExistInContractSchema() {
        val root = JSONObject(locateSchema().readText())
        val c2sSchema = root.getJSONObject("c2s")
        val s2cSchema = root.getJSONObject("s2c")

        val clientFields = SocketEvents.Client::class.java.declaredFields
            .filter { it.type == String::class.java }
            .map { it.get(null) as String }
        assertTrue("Expected > 40 C2S events", clientFields.size > 40)
        for (ev in clientFields) {
            if (ev in PENDING_CONTRACT_C2S && !c2sSchema.has(ev)) continue
            assertTrue("C2S event '$ev' missing from contract/events.schema.json", c2sSchema.has(ev))
        }

        val serverFields = SocketEvents.Server::class.java.declaredFields
            .filter { it.type == String::class.java }
            .map { it.get(null) as String }
        assertTrue("Expected > 60 S2C events", serverFields.size > 60)
        for (ev in serverFields) {
            if (ev in PENDING_CONTRACT_S2C && !s2cSchema.has(ev)) continue
            assertTrue("S2C event '$ev' missing from contract/events.schema.json", s2cSchema.has(ev))
        }

        // Exact bi-directional equality for SEQ_EVENTS against every s2c event with seq: true
        val schemaSeqEvents = mutableSetOf<String>()
        val keys = s2cSchema.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            val def = s2cSchema.optJSONObject(k) ?: continue
            if (def.optBoolean("seq", false)) {
                schemaSeqEvents.add(k)
            }
        }
        assertEquals(
            "SEQ_EVENTS must match contract/events.schema.json seq:true events exactly",
            schemaSeqEvents,
            SocketEvents.SEQ_EVENTS,
        )

        // Exact set equality for all 16 advertised CLIENT_CAPS (including sfuVoice, sameRoom, and newGamePush)
        val expectedCaps = setOf(
            "avatarUrl",
            "casualSpectators",
            "playAgain",
            "assist",
            "tutorial",
            "shoulderView",
            "tournamentVoice",
            "tournamentPairings",
            "tournamentVoiceStatus",
            "badges",
            "cutForABuck",
            "getYourBid",
            "rotatePartners",
            "sfuVoice",
            "sameRoom",
            "newGamePush",
        )
        assertEquals(16, SocketEvents.CLIENT_CAPS.size)
        assertEquals(expectedCaps, SocketEvents.CLIENT_CAPS.toSet())
    }
}
