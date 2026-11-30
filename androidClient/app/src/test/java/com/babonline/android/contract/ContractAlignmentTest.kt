package com.babonline.android.contract

import org.json.JSONObject
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Verifies every C2S and S2C constant in `SocketEvents.kt` exists in `contract/events.schema.json`.
 */
class ContractAlignmentTest {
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
            assertTrue("C2S event '$ev' missing from contract/events.schema.json", c2sSchema.has(ev))
        }

        val serverFields = SocketEvents.Server::class.java.declaredFields
            .filter { it.type == String::class.java }
            .map { it.get(null) as String }
        assertTrue("Expected > 60 S2C events", serverFields.size > 60)
        for (ev in serverFields) {
            assertTrue("S2C event '$ev' missing from contract/events.schema.json", s2cSchema.has(ev))
        }

        // Verify SEQ_EVENTS are all valid S2C events
        for (ev in SocketEvents.SEQ_EVENTS) {
            assertTrue("SEQ_EVENT '$ev' missing from contract s2c", s2cSchema.has(ev))
        }

        // Verify full iOS capability parity including sfuVoice
        assertTrue("avatarUrl cap present", "avatarUrl" in SocketEvents.CLIENT_CAPS)
        assertTrue("sfuVoice cap present", "sfuVoice" in SocketEvents.CLIENT_CAPS)
    }
}
