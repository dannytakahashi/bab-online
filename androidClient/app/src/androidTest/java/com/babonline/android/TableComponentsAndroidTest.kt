package com.babonline.android

import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import com.babonline.android.model.*
import com.babonline.android.table.AnimatedSpritePopup
import com.babonline.android.table.TablePoint
import com.babonline.android.theme.BabTheme
import com.babonline.android.ui.game.GameEndOverlay
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.util.concurrent.atomic.AtomicBoolean

@OptIn(ExperimentalTestApi::class)
class TableComponentsAndroidTest {

    @get:Rule
    val composeRule = createComposeRule(
        effectContext = object : MotionDurationScale {
            override val scaleFactor: Float = 0f
        },
    )

    @Test
    fun animatedSpritePopupFinishesWhenMotionDurationScaleIsZero() {
        val finished = AtomicBoolean(false)
        composeRule.setContent {
            BabTheme {
                // Directly exercises Android "Remove animations" (MotionDurationScale == 0f) for M2.
                AnimatedSpritePopup(
                    assetPath = "images/bore1.png",
                    desc = "Bore",
                    center = TablePoint(100f, 100f),
                    sizeDp = 110f,
                    holdMs = 50L,
                    onFinished = { finished.set(true) },
                )
            }
        }
        composeRule.waitUntil(timeoutMillis = 3_000L) { finished.get() }
        assertTrue("AnimatedSpritePopup must invoke onFinished() and never stick on screen (M2)", finished.get())
    }

    @Test
    fun gameEndOverlayShowsFaultsAndAvgHsiAndKeepsScorecardRowsUnmerged() {
        val table = TableState(
            gameId = "g-end",
            mode = GameMode.CLASSIC,
            phase = GamePhase.ENDED,
            viewerRole = "seat",
            myPosition = 1,
            seats = mapOf(
                1 to SeatInfo(1, "ann", ownerUsername = "ann"),
                2 to SeatInfo(2, "bob", ownerUsername = "bob"),
                3 to SeatInfo(3, "cat", ownerUsername = "cat"),
                4 to SeatInfo(4, "dan", ownerUsername = "dan"),
            ),
            scorecard = listOf(
                ScorecardHand(
                    handNo = 1,
                    handSize = 12,
                    dealer = 1,
                    bids = listOf(JsonPrimitive("3"), JsonPrimitive("3"), JsonPrimitive("3"), JsonPrimitive("3")),
                    took = listOf(3, 3, 3, 3),
                    points = listOf(60, 60),
                    scores = listOf(60, 60),
                ),
            ),
            gameEnd = GameEndData(
                score = TeamPair(120, 90),
                playerStats = listOf(
                    PlayerEndStats(1, "ann", totalBids = 10, totalTricks = 11, setsCaused = 0, avgHsi = 9.5),
                    PlayerEndStats(2, "bob", totalBids = 12, totalTricks = 8, setsCaused = 2, avgHsi = 8.1),
                ),
            ),
        )

        composeRule.setContent {
            BabTheme {
                GameEndOverlay(
                    table = table,
                    hasPlayAgainLobby = false,
                    onReturn = {},
                )
            }
        }

        // gap-parity-5: Faults and Avg HSI labels (never "Sets")
        composeRule.onNodeWithText("Faults").assertIsDisplayed()
        composeRule.onNodeWithText("Avg HSI").assertIsDisplayed()

        // r3-table-2: Switch to Scorecard tab and confirm row node is individually accessible (not merged into scrim)
        composeRule.onNodeWithText("Scorecard").performClick()
        composeRule.onNodeWithTag("scorecard_row_1").assertExists()
    }
}
