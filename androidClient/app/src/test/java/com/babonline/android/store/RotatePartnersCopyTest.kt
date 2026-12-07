package com.babonline.android.store

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Rotate partners in the lobby (owner 2026-12-06): only the host has the switch; everyone else
 * sees the note while it is on and nothing while it is off. The words are the web's
 * (`client/src/ui/screens/GameLobby.js`), as iOS's `RotatePartnersTests` checks.
 */
class RotatePartnersCopyTest {

    @Test
    fun onlyTheHostGetsTheSwitch() {
        assertEquals(RotatePartnersCopy.Shown.HOST_SWITCH, RotatePartnersCopy.shown(isHost = true, on = false))
        assertEquals(RotatePartnersCopy.Shown.HOST_SWITCH, RotatePartnersCopy.shown(isHost = true, on = true))
        assertEquals(RotatePartnersCopy.Shown.NOTE, RotatePartnersCopy.shown(isHost = false, on = true))
        assertEquals(RotatePartnersCopy.Shown.NONE, RotatePartnersCopy.shown(isHost = false, on = false))
    }

    @Test
    fun theWordsAreTheWebs() {
        var dir: File? = File(System.getProperty("user.dir") ?: ".").canonicalFile
        while (dir != null && !File(dir, "client/src/ui/screens/GameLobby.js").exists()) dir = dir.parentFile
        val js = File(requireNotNull(dir) { "repo root not found" }, "client/src/ui/screens/GameLobby.js").readText()
        assertTrue(js.contains("export const ROTATE_LABEL = '${RotatePartnersCopy.LABEL}';"))
        assertTrue(js.contains("export const ROTATE_ON_NOTE = '${RotatePartnersCopy.ON_NOTE}';"))
    }
}
