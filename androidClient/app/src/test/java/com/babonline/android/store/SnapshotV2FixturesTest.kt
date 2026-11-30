package com.babonline.android.store

import com.babonline.android.model.BabJson
import com.babonline.android.model.TableSnapshot
import com.babonline.android.model.TableState
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class SnapshotV2FixturesTest {
    private fun locateFixturesDir(): File {
        val candidates = listOf(
            File("../contract/fixtures/v2"),
            File("../../contract/fixtures/v2"),
            File("../../../contract/fixtures/v2"),
        )
        return candidates.firstOrNull { it.isDirectory }
            ?: error("Could not locate contract/fixtures/v2")
    }

    @Test
    fun decodesAndReducesAllSnapshotV2Fixtures() {
        val dir = locateFixturesDir()
        val files = dir.listFiles { f -> f.extension == "json" && f.name != "index.json" }
            ?.sortedBy { it.name }
            .orEmpty()
        assertTrue("Expected >= 14 snapshot v2 fixtures, found ${files.size}", files.size >= 14)

        for (file in files) {
            val wrapper = JSONObject(file.readText())
            val snapshotJson = wrapper.getJSONObject("snapshot").toString()
            val decoded = BabJson.decodeFromString<TableSnapshot>(snapshotJson)
            assertTrue("Unsupported snapshot in ${file.name}", decoded.isSupported)
            assertEquals(2, decoded.v)
            assertNotNull("Missing parsedStage in ${file.name}", decoded.parsedStage)

            val reduced = TableReducer.applySnapshot(TableState(), decoded, nowElapsedMs = 10_000L)
            assertEquals("gameId mismatch in ${file.name}", decoded.gameId, reduced.state.gameId)
            assertEquals("stage mismatch in ${file.name}", decoded.parsedStage, reduced.state.stage)
            assertEquals("viewerRole mismatch in ${file.name}", decoded.viewer.role, reduced.state.viewerRole)
        }
    }

    @Test
    fun partialLogPreservationAcrossSameGameSnapshot() {
        val dir = locateFixturesDir()
        val file = File(dir, "action-rejected.json")
        val snapshotJson = JSONObject(file.readText()).getJSONObject("snapshot").toString()
        val snap = BabJson.decodeFromString<TableSnapshot>(snapshotJson)

        val initial = TableReducer.applySnapshot(TableState(), snap).state
        val withLog = TableReducer.onGameLogEntry(initial, "Existing log line", "system", null, null, null, logOpen = false).state
        assertEquals(1, withLog.log.size)

        // Applying partial=["log"] snapshot on SAME game must preserve existing log
        val afterPartial = TableReducer.applySnapshot(withLog, snap).state
        assertEquals(1, afterPartial.log.size)
        assertEquals("Existing log line", afterPartial.log.first().message)
    }
}
