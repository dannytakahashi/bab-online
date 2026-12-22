package com.babonline.android

import android.content.Intent
import android.graphics.Bitmap
import android.os.Environment
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.io.FileOutputStream

@RunWith(AndroidJUnit4::class)
class SmokeAndroidTest {
    @get:Rule
    val rule = createEmptyComposeRule()

    private fun saveScreenshot(name: String) {
        val uiAuto = androidx.test.platform.app.InstrumentationRegistry.getInstrumentation().uiAutomation
        uiAuto.executeShellCommand("mkdir -p /sdcard/Download/bab_e2e").close()
        uiAuto.executeShellCommand("screencap -p /sdcard/Download/bab_e2e/$name.png").use { pfd ->
            java.io.FileInputStream(pfd.fileDescriptor).readBytes()
        }
    }

    @Test
    fun fullLiveEndToEndGameAndTournamentFlow() {
        val ctx = ApplicationProvider.getApplicationContext<android.content.Context>()
        // Reset process-scoped session & saved prefs so back-to-back test runs start cleanly on Sign In
        androidx.test.platform.app.InstrumentationRegistry.getInstrumentation().runOnMainSync {
            val app = ctx.applicationContext as BabApplication
            if (app.store.auth.value.isSignedIn) app.socketService.signOut()
        }
        ctx.getSharedPreferences("bab_online_prefs", android.content.Context.MODE_PRIVATE).edit().clear().commit()

        val intent = Intent(ctx, MainActivity::class.java).apply {
            putExtra("serverURL", "http://localhost:3000")
            putExtra("skipSplash", true)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }

        ActivityScenario.launch<MainActivity>(intent).use {
            // 1. Sign In screen
            rule.waitUntil(15_000L) {
                rule.onAllNodesWithText("Sign In").fetchSemanticsNodes().isNotEmpty()
            }
            Thread.sleep(650L)
            saveScreenshot("01_signin")

            // 2. Register a brand new account against the live Node/Mongo server
            rule.onNodeWithText("Create Account").performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithText("Register").fetchSemanticsNodes().isNotEmpty()
            }
            saveScreenshot("02_register")

            val user = "e2e_${System.currentTimeMillis() % 100000}"
            val fields = rule.onAllNodes(hasSetTextAction())
            fields[0].performTextInput(user)
            fields[1].performTextInput("TestPass123!")
            fields[2].performTextInput("TestPass123!")
            androidx.test.espresso.Espresso.closeSoftKeyboard()
            rule.waitUntil(5_000L) {
                rule.onAllNodes(hasText("Register") and isEnabled()).fetchSemanticsNodes().isNotEmpty()
            }
            rule.onNodeWithText("Register").performScrollTo().performClick()

            // 3. Main Room
            rule.waitUntil(15_000L) {
                rule.onAllNodesWithText("New Game").fetchSemanticsNodes().isNotEmpty()
            }
            // Wait for session gate to enable New Game
            rule.waitUntil(10_000L) {
                rule.onAllNodes(hasText("New Game") and isEnabled()).fetchSemanticsNodes().isNotEmpty()
            }
            saveScreenshot("03_main_room")

            // 3a. Tap chat input to verify M6 (no double IME padding when keyboard is open)
            rule.onNodeWithText("Type a message…").performClick()
            Thread.sleep(600L)
            saveScreenshot("03b_main_room_keyboard")
            androidx.test.espresso.Espresso.closeSoftKeyboard()
            Thread.sleep(300L)

            // 3b. Open Leaderboard & Records sheet
            rule.onNodeWithContentDescription("Leaderboard & Records").performClick()
            rule.waitUntil(8_000L) {
                rule.onAllNodesWithText("Records").fetchSemanticsNodes().isNotEmpty()
            }
            Thread.sleep(600L)
            saveScreenshot("11_leaderboard")
            rule.onNodeWithText("Records").performClick()
            Thread.sleep(500L)
            saveScreenshot("12_records")
            rule.onNodeWithText("Done").performClick()
            Thread.sleep(300L)

            // 3c. Open full-screen Settings, Profile, Avatar Picker, sub-screens & Game History
            rule.onNodeWithContentDescription("Account Settings").performClick()
            rule.waitUntil(8_000L) {
                rule.onAllNodesWithTag("settingsProfileRow").fetchSemanticsNodes().isNotEmpty()
            }
            Thread.sleep(600L)
            saveScreenshot("13_account_settings")
            rule.onNodeWithTag("settingsProfileRow").performClick()
            rule.waitUntil(8_000L) {
                rule.onAllNodesWithText("Choose Avatar").fetchSemanticsNodes().isNotEmpty()
            }
            Thread.sleep(400L)
            saveScreenshot("13b_settings_profile")
            rule.onNodeWithText("Choose Avatar").performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithText("Cancel").fetchSemanticsNodes().isNotEmpty()
            }
            Thread.sleep(400L)
            saveScreenshot("14_avatar_picker")
            rule.onNodeWithText("Cancel").performClick()
            Thread.sleep(300L)
            rule.onNodeWithContentDescription("Back").performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithTag("settingsChangePasswordRow").fetchSemanticsNodes().isNotEmpty()
            }
            rule.onNodeWithTag("settingsChangePasswordRow").performScrollTo().performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithTag("changePasswordSubmit").fetchSemanticsNodes().isNotEmpty()
            }
            Thread.sleep(300L)
            saveScreenshot("13c_settings_change_password")
            rule.onNodeWithContentDescription("Back").performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithTag("settingsBlockedUsersRow").fetchSemanticsNodes().isNotEmpty()
            }
            rule.onNodeWithTag("settingsBlockedUsersRow").performScrollTo().performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithText("No blocked users").fetchSemanticsNodes().isNotEmpty()
            }
            Thread.sleep(300L)
            saveScreenshot("13d_settings_blocked_users")
            rule.onNodeWithContentDescription("Back").performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithTag("settingsDeleteAccountRow").fetchSemanticsNodes().isNotEmpty()
            }
            rule.onNodeWithTag("settingsDeleteAccountRow").performScrollTo().performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithTag("deleteAccountSubmit").fetchSemanticsNodes().isNotEmpty()
            }
            Thread.sleep(300L)
            saveScreenshot("13e_settings_delete_account")
            rule.onNodeWithContentDescription("Back").performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithTag("settingsGameHistoryRow").fetchSemanticsNodes().isNotEmpty()
            }
            rule.onNodeWithTag("settingsGameHistoryRow").performScrollTo().performClick()
            rule.waitUntil(8_000L) {
                rule.onAllNodesWithText("No games here yet", substring = true).fetchSemanticsNodes().isNotEmpty()
            }
            Thread.sleep(400L)
            saveScreenshot("16_game_history")
            rule.onNodeWithText("Done").performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithTag("settingsScreen").fetchSemanticsNodes().isNotEmpty()
            }
            rule.onNodeWithContentDescription("Back").performClick()
            Thread.sleep(300L)

            // 4. Create Back Alley Bridge lobby & add 3 bots
            rule.onNodeWithText("New Game").performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithText("Back Alley Bridge").fetchSemanticsNodes().isNotEmpty()
            }
            rule.onNodeWithText("Back Alley Bridge").performClick()

            rule.waitUntil(10_000L) {
                rule.onAllNodesWithText("Add Bot").fetchSemanticsNodes().isNotEmpty()
            }
            repeat(3) {
                rule.waitUntil(5_000L) {
                    rule.onAllNodes(hasText("Add Bot") and isEnabled()).fetchSemanticsNodes().isNotEmpty()
                }
                rule.onNodeWithText("Add Bot").performClick()
                Thread.sleep(450L)
            }
            saveScreenshot("04_game_lobby")

            // 5. Ready up -> Draw phase
            rule.onNodeWithText("Ready").performClick()
            rule.waitUntil(15_000L) {
                rule.onAllNodesWithText("Tap Deck to Draw").fetchSemanticsNodes().isNotEmpty()
            }
            saveScreenshot("05_draw_phase")

            // 6. Tap Deck to Draw -> Wait for Bidding (D9 removed "Place Your Bid" title; wait for "Submit")
            rule.onNodeWithText("Tap Deck to Draw").performClick()
            rule.waitUntil(25_000L) {
                rule.onAllNodesWithText("Submit").fetchSemanticsNodes().isNotEmpty()
            }
            Thread.sleep(400L)
            saveScreenshot("06_bidding_table")

            // 7. Ask /help bot advice!
            rule.onNodeWithContentDescription("Ask a bot for advice").performClick()
            rule.waitUntil(10_000L) {
                rule.onAllNodesWithText("Bot Advice").fetchSemanticsNodes().isNotEmpty()
            }
            saveScreenshot("07_help_advice")
            rule.onNodeWithContentDescription("Dismiss advice").performClick()

            // 8. Place bid "2" and submit -> Enter Playing phase & play a real card to complete Trick 1!
            rule.onNodeWithTag("bid_cell_2").performClick()
            rule.onNodeWithText("Submit").performClick()
            rule.waitUntil(20_000L) {
                rule.onAllNodesWithText("Submit").fetchSemanticsNodes().isEmpty()
            }
            // Wait for our play turn and play a legal card (two-tap: lift then play)
            val playableMatcher = SemanticsMatcher.expectValue(
                androidx.compose.ui.semantics.SemanticsProperties.StateDescription,
                "Playable",
            )
            rule.waitUntil(20_000L) {
                rule.onAllNodes(playableMatcher).fetchSemanticsNodes().isNotEmpty()
            }
            saveScreenshot("08_playing_table")
            // Tap the visible left strip of the card (center may be overlapped by the next card to the right on a singleton!)
            rule.onAllNodes(playableMatcher).onFirst().performTouchInput {
                click(androidx.compose.ui.geometry.Offset(width * 0.14f, height * 0.5f))
            }
            val selectedMatcher = SemanticsMatcher.expectValue(
                androidx.compose.ui.semantics.SemanticsProperties.StateDescription,
                "Selected, tap again to play",
            )
            rule.waitUntil(5_000L) {
                rule.onAllNodes(selectedMatcher).fetchSemanticsNodes().isNotEmpty()
            }
            rule.onAllNodes(selectedMatcher).onFirst().performTouchInput {
                click(androidx.compose.ui.geometry.Offset(width * 0.14f, height * 0.5f))
            }
            // Wait until Trick 1 completes (our next play turn arrives or our team's pile becomes tappable)
            rule.waitUntil(25_000L) {
                rule.onAllNodes(playableMatcher).fetchSemanticsNodes().isNotEmpty() ||
                    rule.onAllNodesWithTag("history.pile.team").fetchSemanticsNodes().isNotEmpty()
            }
            Thread.sleep(500L)
            saveScreenshot("08c_after_trick1")
            // "Last trick" pill is gone; if our team won trick 1, verify tapping the pile opens trick review
            assertTrue(rule.onAllNodesWithText("Last trick").fetchSemanticsNodes().isEmpty())
            if (rule.onAllNodesWithTag("history.pile.team").fetchSemanticsNodes().isNotEmpty()) {
                rule.onNodeWithTag("history.pile.team").performClick()
                rule.waitUntil(3_000L) {
                    rule.onAllNodesWithTag("trickReview").fetchSemanticsNodes().isNotEmpty()
                }
                Thread.sleep(300L)
                saveScreenshot("08b_trick_review")
                rule.onNodeWithTag("history.pile.team").performClick()
            }

            // 9. Open Game Log drawer & Scorecard (verify live trump, bid, and trick-won lines!)
            rule.onNodeWithContentDescription("Game Log").performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithText("Game Log").fetchSemanticsNodes().isNotEmpty()
            }
            rule.onAllNodesWithText("Trump:", substring = true).onFirst().assertExists()
            rule.onAllNodesWithText("bid 2", substring = true).onFirst().assertExists()
            rule.onAllNodesWithText("won the trick", substring = true).onFirst().assertExists()
            saveScreenshot("09_game_log")
            rule.onNodeWithContentDescription("Close log").performClick()
            Thread.sleep(300L)

            // Open Scorecard sheet from ScoreBar
            rule.onNodeWithText("Hand 12", substring = true).performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithText("Scorecard").fetchSemanticsNodes().isNotEmpty()
            }
            Thread.sleep(400L)
            saveScreenshot("15_scorecard")
            rule.onNodeWithText("Done").performClick()
            Thread.sleep(300L)

            // 10. Exit game back to Main Room, then open a Tournament lobby!
            rule.onNodeWithText("Exit").performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithText("Exit Game").fetchSemanticsNodes().isNotEmpty()
            }
            rule.onNodeWithText("Exit Game").performClick()

            rule.waitUntil(15_000L) {
                rule.onAllNodes(hasText("New Game") and isEnabled()).fetchSemanticsNodes().isNotEmpty()
            }
            rule.onNodeWithText("New Game").performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithText("Tournament").fetchSemanticsNodes().isNotEmpty()
            }
            rule.onNodeWithText("Tournament").performClick()
            rule.waitUntil(10_000L) {
                rule.onAllNodesWithText("Rounds").fetchSemanticsNodes().isNotEmpty()
            }
            saveScreenshot("10_tournament_lobby")
        }
    }
}
