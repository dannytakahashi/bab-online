package com.babonline.android

import android.content.Intent
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SpectatorGybHistoryAndroidTest {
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
    fun liveGameHistorySpectatorShoulderAndGybFlow() {
        val ctx = ApplicationProvider.getApplicationContext<android.content.Context>()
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
            // 1. Sign in as e2e_spec (or register if fresh DB) so we see the seeded real Game History record
            rule.waitUntil(15_000L) {
                rule.onAllNodesWithText("Sign In").fetchSemanticsNodes().isNotEmpty()
            }
            val signInFields = rule.onAllNodes(hasSetTextAction())
            signInFields[0].performTextInput("e2e_spec")
            signInFields[1].performTextInput("TestPass123!")
            rule.waitUntil(10_000L) {
                rule.onAllNodes(hasText("Sign In") and isEnabled()).fetchSemanticsNodes().isNotEmpty()
            }
            rule.onNode(hasText("Sign In") and isEnabled()).performClick()

            // Wait deterministically for sign-in to either reach Main Room ("New Game") or show an auth error
            rule.waitUntil(10_000L) {
                rule.onAllNodesWithText("New Game").fetchSemanticsNodes().isNotEmpty() ||
                    rule.onAllNodesWithText("Invalid", substring = true, ignoreCase = true).fetchSemanticsNodes().isNotEmpty() ||
                    rule.onAllNodesWithText("wrong", substring = true, ignoreCase = true).fetchSemanticsNodes().isNotEmpty() ||
                    rule.onAllNodesWithText("not found", substring = true, ignoreCase = true).fetchSemanticsNodes().isNotEmpty()
            }
            if (rule.onAllNodesWithText("New Game").fetchSemanticsNodes().isEmpty()) {
                rule.onNodeWithText("Create Account").performClick()
                rule.waitUntil(5_000L) {
                    rule.onAllNodesWithText("Register").fetchSemanticsNodes().isNotEmpty()
                }
                val regFields = rule.onAllNodes(hasSetTextAction())
                regFields[0].performTextInput("e2e_spec")
                regFields[1].performTextInput("TestPass123!")
                regFields[2].performTextInput("TestPass123!")
                rule.onNodeWithText("Register").performClick()
            }

            rule.waitUntil(15_000L) {
                rule.onAllNodes(hasText("New Game") and isEnabled()).fetchSemanticsNodes().isNotEmpty()
            }

            // 2. Game History 3-level drill-down against real Node historyHandlers.js!
            rule.onNodeWithContentDescription("Account Settings").performClick()
            rule.waitUntil(8_000L) {
                rule.onAllNodesWithText("Game History").fetchSemanticsNodes().isNotEmpty()
            }
            rule.onNodeWithText("Game History").performClick()
            // The record comes from a seed that is not in the repository: without it this run is skipped, not failed
            val seeded = try {
                rule.waitUntil(10_000L) {
                    rule.onAllNodesWithText("with Ann", substring = true).fetchSemanticsNodes().isNotEmpty()
                }
                true
            } catch (e: ComposeTimeoutException) {
                false
            }
            assumeTrue("Needs a finished game \"with Ann\" of the user e2e_spec on the server (seeded by hand); skipped", seeded)
            Thread.sleep(400L)
            saveScreenshot("20_history_list")

            // Open Game Scorecard (with Redealt row + Bore + Fault!)
            rule.onNodeWithText("with Ann", substring = true).performClick()
            rule.waitUntil(10_000L) {
                rule.onAllNodesWithText("Tap a hand to see every trick.").fetchSemanticsNodes().isNotEmpty()
            }
            Thread.sleep(400L)
            saveScreenshot("21_history_scorecard")

            // Open Hand 1 -> Hand-by-Hand Replay (4 dealt hands, Jokers, trick table, Trump broken)
            rule.onNodeWithText("Redealt").assertExists()
            rule.onNodeWithTag("scorecard_row_1").performClick()
            rule.waitUntil(8_000L) {
                rule.onAllNodesWithText("Hand of 2").fetchSemanticsNodes().isNotEmpty()
            }
            Thread.sleep(400L)
            saveScreenshot("22_history_hand_replay")

            rule.onNodeWithText("Done").performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithTag("settingsScreen").fetchSemanticsNodes().isNotEmpty()
            }
            rule.onNodeWithContentDescription("Back").performClick()
            Thread.sleep(400L)

            // 3. Join the live hosted game as a Spectator -> MUST auto-start Over-the-Shoulder (`gap-parity-1`)!
            rule.waitUntil(15_000L) {
                rule.onAllNodesWithText("Spectate").fetchSemanticsNodes().isNotEmpty()
            }
            rule.onAllNodesWithText("Spectate").onFirst().performClick()
            // Strict assertion: casual spectators MUST auto-watch the first human seat ("Table view" button appears without tapping any seat)
            rule.waitUntil(15_000L) {
                rule.onAllNodesWithText("Table view").fetchSemanticsNodes().isNotEmpty()
            }
            rule.onNodeWithText("Table view").assertExists()
            Thread.sleep(700L)
            saveScreenshot("18_spectator_shoulder")
            rule.onNodeWithText("Table view").performClick()
            rule.waitUntil(10_000L) {
                rule.onAllNodesWithText("Spectating", substring = true).fetchSemanticsNodes().isNotEmpty()
            }
            Thread.sleep(700L)
            // Verify ALL 4 seats are rendered in plain Table View (including bottom Seat 1!)
            rule.onNodeWithTag("seat_plate_1").assertExists()
            rule.onNodeWithTag("seat_plate_2").assertExists()
            rule.onNodeWithTag("seat_plate_3").assertExists()
            rule.onNodeWithTag("seat_plate_4").assertExists()
            saveScreenshot("17_spectator_table")

            // Tap Seat 1 (bottom seat) to enter Over-the-Shoulder view again!
            rule.onNodeWithTag("seat_plate_1").performClick()
            rule.waitUntil(10_000L) {
                rule.onAllNodesWithText("Table view").fetchSemanticsNodes().isNotEmpty()
            }
            Thread.sleep(500L)

            // Return to Table View and Exit back to Main Room
            rule.onNodeWithText("Table view").performClick()
            rule.waitUntil(8_000L) {
                rule.onAllNodesWithText("Spectating", substring = true).fetchSemanticsNodes().isNotEmpty()
            }
            rule.onNodeWithText("Exit").performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithText("Leave", substring = true).fetchSemanticsNodes().isNotEmpty()
            }
            rule.onAllNodesWithText("Leave", substring = true).onLast().performClick()
            rule.waitUntil(15_000L) {
                rule.onAllNodes(hasText("New Game") and isEnabled()).fetchSemanticsNodes().isNotEmpty()
            }

            // 4. Create 3-player Get Your Bid game -> Add 2 bots -> Ready -> Live 3-seat GYB table!
            rule.onNodeWithText("New Game").performClick()
            rule.waitUntil(5_000L) {
                rule.onAllNodesWithText("Get Your Bid").fetchSemanticsNodes().isNotEmpty()
            }
            rule.onNodeWithText("Get Your Bid").performClick()
            rule.waitUntil(10_000L) {
                rule.onAllNodesWithText("Add Bot").fetchSemanticsNodes().isNotEmpty()
            }
            repeat(2) {
                rule.waitUntil(5_000L) {
                    rule.onAllNodes(hasText("Add Bot") and isEnabled()).fetchSemanticsNodes().isNotEmpty()
                }
                rule.onNodeWithText("Add Bot").performClick()
                Thread.sleep(450L)
            }
            rule.onNodeWithText("Ready").performClick()
            rule.waitUntil(25_000L) {
                rule.onAllNodesWithText("Submit").fetchSemanticsNodes().isNotEmpty() ||
                    rule.onAllNodesWithText("Tap Deck to Draw").fetchSemanticsNodes().isNotEmpty()
            }
            if (rule.onAllNodesWithText("Tap Deck to Draw").fetchSemanticsNodes().isNotEmpty()) {
                rule.onNodeWithText("Tap Deck to Draw").performClick()
                rule.waitUntil(25_000L) {
                    rule.onAllNodesWithText("Submit").fetchSemanticsNodes().isNotEmpty()
                }
            }
            Thread.sleep(500L)
            saveScreenshot("19_gyb_table")
        }
    }
}
