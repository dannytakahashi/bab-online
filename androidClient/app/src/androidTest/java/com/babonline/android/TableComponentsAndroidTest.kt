package com.babonline.android

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import com.babonline.android.model.*
import com.babonline.android.store.VoiceUiState
import com.babonline.android.table.AnimatedSpritePopup
import com.babonline.android.table.TablePoint
import com.babonline.android.theme.BabTheme
import com.babonline.android.ui.game.BidOverlay
import com.babonline.android.ui.game.GameEndOverlay
import com.babonline.android.ui.game.GameScreen
import com.babonline.android.ui.game.UnreadableTableOverlay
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

        val returned = AtomicBoolean(false)
        composeRule.setContent {
            BabTheme {
                GameEndOverlay(
                    table = table,
                    hasPlayAgainLobby = false,
                    onReturn = { returned.set(true) },
                )
            }
        }

        // D12: Summary/Scorecard segmented control sits ABOVE the Victory! headline
        val summaryBounds = composeRule.onNodeWithText("Summary").getUnclippedBoundsInRoot()
        val headlineBounds = composeRule.onNodeWithText("Victory!").getUnclippedBoundsInRoot()
        assertTrue(
            "D12: Summary/Scorecard picker (${summaryBounds.top}) must be above result headline (${headlineBounds.top})",
            summaryBounds.top < headlineBounds.top,
        )

        // gap-parity-5: Faults and Avg HSI labels (never "Sets")
        composeRule.onNodeWithText("Faults").assertIsDisplayed()
        composeRule.onNodeWithText("Avg HSI").assertIsDisplayed()

        // Capture D12 Game End screenshot before switching to Scorecard
        val uiAuto = androidx.test.platform.app.InstrumentationRegistry.getInstrumentation().uiAutomation
        uiAuto.executeShellCommand("mkdir -p /sdcard/Download/bab_e2e").close()
        uiAuto.executeShellCommand("screencap -p /sdcard/Download/bab_e2e/24_game_end_d12.png").use { pfd ->
            java.io.FileInputStream(pfd.fileDescriptor).readBytes()
        }

        // B2 + r3-table-2: Tap Scorecard tab with 4px finger movement — scrim must NOT cancel the tap!
        composeRule.onNodeWithText("Scorecard").performTouchInput {
            down(center)
            moveBy(Offset(4f, 4f))
            up()
        }
        composeRule.onNodeWithTag("scorecard_row_1").assertExists()

        // B2: Tap Return to Lobby with 4px finger movement — must invoke onReturn!
        composeRule.onNodeWithText("Return to Lobby").performTouchInput {
            down(center)
            moveBy(Offset(4f, 4f))
            up()
        }
        assertTrue("B2: Return to Lobby tap with 4px finger slide must fire onReturn", returned.get())
    }

    @Test
    fun unreadableTableOverlayRetryWorksWithFingerMovement() {
        val retried = AtomicBoolean(false)
        composeRule.setContent {
            BabTheme {
                UnreadableTableOverlay(
                    reason = "Snapshot mismatch",
                    retrying = false,
                    onRetry = { retried.set(true) },
                    onLeave = {},
                )
            }
        }
        // B2: Tap Retry with 4px finger movement — scrim must NOT consume MOVE in Main pass!
        composeRule.onNodeWithText("Retry").performTouchInput {
            down(center)
            moveBy(Offset(4f, 4f))
            up()
        }
        assertTrue("B2: UnreadableTableOverlay Retry tap with 4px finger slide must fire onRetry", retried.get())
    }

    @Test
    fun bidOverlayMatchesD9WithoutTitleAndWithBottomHsi() {
        val table = TableState(
            gameId = "g-bid",
            mode = GameMode.CLASSIC,
            phase = GamePhase.BIDDING,
            handSize = 12,
            viewerRole = "seat",
            myPosition = 1,
            currentTurn = 1,
            seats = mapOf(
                1 to SeatInfo(1, "ann", ownerUsername = "ann", hsi = 135.8),
                2 to SeatInfo(2, "bob", ownerUsername = "bob", bid = "1"),
                3 to SeatInfo(3, "cat", ownerUsername = "cat", bid = "B"),
                4 to SeatInfo(4, "dan", ownerUsername = "dan"),
            ),
        )
        composeRule.setContent {
            BabTheme {
                BidOverlay(
                    table = table,
                    onSubmitBid = {},
                    onAskHelp = {},
                )
            }
        }
        // D9: No "Place Your Bid" title, HSI in bottom row, Submit button present
        composeRule.onNodeWithText("Place Your Bid").assertDoesNotExist()
        composeRule.onNodeWithText("HSI 135.8").assertIsDisplayed()
        composeRule.onNodeWithText("Submit").assertIsDisplayed()
    }

    @Test
    fun m10CompactLandscapeBidOverlayKeepsSubmitVisibleWithoutScrolling() {
        val table = TableState(
            gameId = "g-bid-compact",
            mode = GameMode.GYB,
            phase = GamePhase.BIDDING,
            handSize = 12,
            dealer = 1,
            viewerRole = "seat",
            myPosition = 1,
            currentTurn = 1,
            seats = mapOf(
                1 to SeatInfo(1, "ann", ownerUsername = "ann", hsi = 110.2),
                2 to SeatInfo(2, "bob", ownerUsername = "bob", bid = "5"),
                3 to SeatInfo(3, "cat", ownerUsername = "cat", bid = "5"),
            ),
            bidsByPosition = mapOf(2 to "5", 3 to "5"),
        )
        composeRule.setContent {
            BabTheme {
                // Available vertical room on a 360dp landscape phone after ScoreBar (~74dp) + nav (~24dp) = ~262dp
                Box(modifier = Modifier.size(width = 640.dp, height = 270.dp)) {
                    BidOverlay(
                        table = table,
                        isCompactHeight = true,
                        onSubmitBid = {},
                        onAskHelp = {},
                    )
                }
            }
        }
        // D9 / r5-sheets-8: GYB dealer forbidden bid copy restored ("Forbidden Bid: 2")
        composeRule.onNodeWithText("Forbidden Bid: 2").assertIsDisplayed()
        // M10: Submit button stays fully visible inside compact landscape height without scrolling
        val submitBounds = composeRule.onNodeWithText("Submit").assertIsDisplayed().getUnclippedBoundsInRoot()
        assertTrue(
            "M10: Submit bottom (${submitBounds.bottom}) must fit inside 270.dp available height without scrolling",
            submitBounds.bottom <= 270.dp,
        )
    }

    @Test
    fun r4Ui3GameEndOverlayClearsBackgroundTableSemantics() {
        val table = TableState(
            gameId = "g-a11y",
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
            gameEnd = GameEndData(
                score = TeamPair(120, 80),
                playerStats = listOf(PlayerEndStats(1, "ann", 10, 10, 0, 9.0)),
            ),
        )
        composeRule.setContent {
            BabTheme {
                GameScreen(
                    table = table,
                    myUsername = "ann",
                    blockedUsers = emptySet(),
                    hasPlayAgainLobby = false,
                    soundEnabled = true,
                    voice = VoiceUiState(),
                    onDrawCard = {},
                    onSubmitBid = {},
                    onPlayCard = {},
                    onIllegalCardTap = {},
                    onAskHelp = {},
                    onToggleTutorial = {},
                    onDismissHint = {},
                    onDismissTip = {},
                    onSendChat = {},
                    onLeaveGame = {},
                    onReturnFromGameEnd = {},
                    onForceResign = {},
                    onDismissIdleOffer = {},
                    onWatchHand = {},
                    onToggleSound = {},
                    onToggleVoiceMute = {},
                    onOpenVoicePanel = {},
                    onInspectUser = {},
                    onReportUser = { _, _ -> },
                    onBlockUser = {},
                    onRetrySnapshot = {},
                    onLogOpenChanged = {},
                    onEffectDone = {},
                    onBubbleExpired = {},
                )
            }
        }
        // GameEndOverlay content is present in semantics tree
        composeRule.onNodeWithText("Return to Lobby").assertIsDisplayed()
        // r4-ui-3: background table controls behind GameEndOverlay MUST be stripped by clearAndSetSemantics {}
        // (reverting to hideFromAccessibility() leaves "Exit" / "Leave game" reachable in TalkBack!)
        composeRule.onNodeWithText("Exit").assertDoesNotExist()
        composeRule.onNodeWithContentDescription("Leave game").assertDoesNotExist()
    }

    @Test
    fun m5SignInScreenSetsPasswordSemanticsAndAutofillContentType() {
        composeRule.setContent {
            BabTheme {
                com.babonline.android.ui.auth.SignInScreen(
                    auth = com.babonline.android.store.AuthUiState(),
                    initialUsername = "",
                    isConnected = true,
                    onSignIn = { _, _ -> },
                    onGoToRegister = {},
                )
            }
        }
        // M5: Password field has Password semantics AND ContentType.Password autofill metadata
        composeRule.onNode(
            androidx.compose.ui.test.SemanticsMatcher.keyIsDefined(androidx.compose.ui.semantics.SemanticsProperties.Password),
        ).assertIsDisplayed()
        composeRule.onNode(
            androidx.compose.ui.test.SemanticsMatcher.expectValue(
                androidx.compose.ui.semantics.SemanticsProperties.ContentType,
                androidx.compose.ui.autofill.ContentType.Password,
            ),
        ).assertIsDisplayed()
    }
}
