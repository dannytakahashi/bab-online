package com.babonline.android

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertHasNoClickAction
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.DpRect
import androidx.compose.ui.unit.dp
import com.babonline.android.model.*
import com.babonline.android.rules.PlayedCardEntry
import com.babonline.android.store.VoiceUiState
import com.babonline.android.table.AnimatedSpritePopup
import com.babonline.android.table.TableChromeLayout
import com.babonline.android.table.TablePoint
import com.babonline.android.theme.BabTheme
import com.babonline.android.ui.game.BidOverlay
import com.babonline.android.ui.game.GameEndOverlay
import com.babonline.android.ui.game.GameScreen
import com.babonline.android.ui.game.TAKE_BACK_CAPTION
import com.babonline.android.ui.game.UnreadableTableOverlay
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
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
        // Classic 12-card hand WITH bid clock: if M10 were reverted (putting bulb + clock above the sheet
        // and keeping 40dp cells), the sheet would exceed 250dp and clip Submit; with M10 compact layout it fits!
        val table = TableState(
            gameId = "g-bid-compact",
            mode = GameMode.CLASSIC,
            phase = GamePhase.BIDDING,
            handSize = 12,
            dealer = 1,
            viewerRole = "seat",
            myPosition = 1,
            currentTurn = 1,
            bidClock = BidClockState(
                position = 1,
                deadlineElapsedMs = android.os.SystemClock.elapsedRealtime() + 20_000L,
                durationMs = 20_000L,
            ),
            seats = mapOf(
                1 to SeatInfo(1, "ann", ownerUsername = "ann", hsi = 110.2),
                2 to SeatInfo(2, "bob", ownerUsername = "bob", bid = "3"),
                3 to SeatInfo(3, "cat", ownerUsername = "cat", bid = "4"),
                4 to SeatInfo(4, "dan", ownerUsername = "dan", bid = "3"),
            ),
            bidsByPosition = mapOf(2 to "3", 3 to "4", 4 to "3"),
        )
        var compactMode by mutableStateOf(true)
        composeRule.setContent {
            BabTheme {
                Box(modifier = Modifier.size(width = 640.dp, height = 400.dp)) {
                    BidOverlay(
                        table = table,
                        isCompactHeight = compactMode,
                        onSubmitBid = {},
                        onAskHelp = {},
                    )
                }
            }
        }
        // M10: On a 360dp landscape phone, ScoreBar (~74dp) + hand (~65dp) + nav (~24dp) leave ~180dp for BidOverlay.
        // With isCompactHeight = true, Submit fits completely inside 180.dp without scrolling!
        val compactSubmit = composeRule.onNodeWithText("Submit").assertIsDisplayed().getUnclippedBoundsInRoot()
        assertTrue(
            "M10: compact Submit bottom (${compactSubmit.bottom}) must fit inside 180.dp landscape room without scrolling",
            compactSubmit.bottom <= 180.dp,
        )
        // Prove reverting M10 (isCompactHeight = false) pushes Submit past 180.dp (r6-rest-3)!
        composeRule.runOnIdle { compactMode = false }
        composeRule.waitForIdle()
        val nonCompactSubmit = composeRule.onNodeWithText("Submit").getUnclippedBoundsInRoot()
        assertTrue(
            "r6-rest-3: non-compact Submit bottom (${nonCompactSubmit.bottom}) must exceed 180.dp (and compact ${compactSubmit.bottom} + 40.dp)",
            nonCompactSubmit.bottom > 180.dp && nonCompactSubmit.bottom > compactSubmit.bottom + 40.dp,
        )
    }

    @Test
    fun r4Ui3UnreadableTableOverlayClearsBackgroundExitSemanticsDuringPlay() {
        // Use GamePhase.PLAYING where "Exit" IS actually rendered on the table behind UnreadableTableOverlay;
        // reverting clearAndSetSemantics {} immediately exposes "Exit" in the semantics tree and fails this test!
        val table = TableState(
            gameId = "g-a11y",
            mode = GameMode.CLASSIC,
            phase = GamePhase.PLAYING,
            viewerRole = "seat",
            myPosition = 1,
            unreadableReason = "Snapshot mismatch",
            seats = mapOf(
                1 to SeatInfo(1, "ann", ownerUsername = "ann"),
                2 to SeatInfo(2, "bob", ownerUsername = "bob"),
                3 to SeatInfo(3, "cat", ownerUsername = "cat"),
                4 to SeatInfo(4, "dan", ownerUsername = "dan"),
            ),
        )
        composeRule.setContent {
            BabTheme {
                TestGameScreen(table)
            }
        }
        // UnreadableTableOverlay Retry button is displayed
        composeRule.onNodeWithText("Retry").assertIsDisplayed()
        // r4-ui-3: "Exit" from the underlying PLAYING table MUST be stripped by clearAndSetSemantics {}
        composeRule.onNodeWithText("Exit").assertDoesNotExist()
    }

    @Composable
    private fun TestGameScreen(table: TableState, onTakeBackControl: () -> Unit = {}) {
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
            onTakeBackControl = onTakeBackControl,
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

    private fun seats() = mapOf(
        1 to SeatInfo(1, "ann", ownerUsername = "ann", bid = "3", hsi = 110.2),
        2 to SeatInfo(2, "bob", ownerUsername = "bob", bid = "3"),
        3 to SeatInfo(3, "cat", ownerUsername = "cat", bid = "4"),
        4 to SeatInfo(4, "dan", ownerUsername = "dan", bid = "2"),
    )

    private fun playing(log: List<TableLogEntry> = emptyList()) = TableState(
        gameId = "g-play",
        mode = GameMode.CLASSIC,
        stage = SnapshotStage.PLAYING,
        phase = GamePhase.PLAYING,
        handSize = 12,
        viewerRole = "seat",
        myPosition = 1,
        currentTurn = 2,
        leadPosition = 2,
        hand = Rank.entries.filter { it != Rank.HI && it != Rank.LO }.take(12).map { Card(Suit.SPADES, it) },
        seats = seats(),
        log = log,
    )

    private fun DpRect.overlaps(o: DpRect) = left < o.right && o.left < right && top < o.bottom && o.top < bottom

    // The announcer is in the semantics tree, small, not tappable, and its text stays until the next news.
    @Test
    fun announcerStaysInTheTreeAndHoldsItsText() {
        val old = TableLogEntry(id = 1, message = "Bob won the trick (0-1)", type = "trick")
        var table by mutableStateOf(playing(listOf(old)))
        composeRule.setContent { BabTheme { TestGameScreen(table) } }
        val node = composeRule.onNodeWithTag("table_announcer").assertExists()
        node.assert(SemanticsMatcher.expectValue(SemanticsProperties.LiveRegion, LiveRegionMode.Polite))
        node.assertHasNoClickAction()
        // Joining reads nothing old
        composeRule.mainClock.advanceTimeBy(1_000L)
        node.assert(SemanticsMatcher.expectValue(SemanticsProperties.ContentDescription, listOf("")))

        val news = TableLogEntry(id = 2, message = "ann won the trick (1-1)", type = "trick")
        composeRule.runOnIdle { table = table.copy(log = table.log + news, currentTurn = 1) }
        composeRule.waitUntil(5_000L) {
            composeRule.onAllNodes(hasContentDescription("ann won the trick (1-1). Your turn to play", substring = true))
                .fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.mainClock.advanceTimeBy(5_000L)
        node.assert(hasContentDescription("ann won the trick (1-1). Your turn to play", substring = true))
    }

    @Test
    fun announcerStaysInTheTreeBehindAModal() {
        composeRule.setContent { BabTheme { TestGameScreen(playing().copy(unreadableReason = "Snapshot mismatch")) } }
        composeRule.onNodeWithTag("table_announcer").assertExists()
    }

    // A phone in landscape: the tip and advice sit beside the trick, clear of the seats' bid boxes.
    @Test
    fun landscapeAdviceDocksBesideTheTrick() {
        val table = playing().copy(
            currentTurn = 1,
            activeTip = AssistHint(source = "tutorial", kind = "tip", headline = "Leading", reasons = listOf("You lead the first trick.")),
            activeHint = AssistHint(source = "help", kind = "card", turnKey = "1|PLAYING|1|4|0", headline = "Play the 6", reasons = listOf("Low card")),
        )
        composeRule.setContent {
            BabTheme {
                Box(modifier = Modifier.requiredSize(width = 914.dp, height = 411.dp).testTag("pane")) { TestGameScreen(table) }
            }
        }
        composeRule.waitForIdle()
        val column = composeRule.onNodeWithTag("assist_column").getUnclippedBoundsInRoot()
        val paneCenter = composeRule.onNodeWithTag("pane").getUnclippedBoundsInRoot().let { (it.left + it.right) / 2 }
        assertTrue("column (${column.left}) right of the table's middle", column.left > paneCenter + 20.dp)
        for (bid in listOf("Bid 2", "Bid 3")) {
            composeRule.onAllNodes(hasContentDescription(bid)).fetchSemanticsNodes().indices.forEach { i ->
                val box = composeRule.onAllNodes(hasContentDescription(bid))[i].getUnclippedBoundsInRoot()
                assertTrue("column $column clear of $bid $box", !column.overlaps(box))
            }
        }
    }

    // A phone in landscape: the partner's bid is drawn, after the name.
    @Test
    fun landscapePartnersBidIsAfterTheName() {
        composeRule.setContent {
            BabTheme { Box(modifier = Modifier.requiredSize(width = 914.dp, height = 411.dp)) { TestGameScreen(playing()) } }
        }
        val bid = composeRule.onNodeWithTag("plate_bid", useUnmergedTree = true).assertIsDisplayed().getUnclippedBoundsInRoot()
        val plate = composeRule.onNodeWithTag("seat_plate_3").getUnclippedBoundsInRoot()
        assertTrue("bid $bid right of the avatar and name of $plate", bid.left > plate.left + 60.dp)
    }

    // Split screen: the trick ends above "Take back control", also once my last card is played.
    @Test
    fun splitScreenTakeBackBarIsBelowTheTrickToTheLastCard() {
        var table by mutableStateOf(
            playing().copy(
                viewerRole = "lazyWatcher",
                currentTrick = listOf(PlayedCardEntry(1, Card(Suit.HEARTS, Rank.ACE))),
            ),
        )
        composeRule.setContent {
            BabTheme { Box(modifier = Modifier.requiredSize(width = 411.dp, height = 440.dp)) { TestGameScreen(table) } }
        }
        composeRule.mainClock.advanceTimeBy(1_000L)
        fun card() = composeRule.onNodeWithContentDescription("played by ann", substring = true).getUnclippedBoundsInRoot()
        val before = card()
        val pill = composeRule.onNodeWithTag("take_back_bar").getUnclippedBoundsInRoot()
        assertTrue("card $before above the pill $pill", !before.overlaps(pill))
        composeRule.runOnIdle { table = table.copy(hand = emptyList()) }
        composeRule.mainClock.advanceTimeBy(1_000L)
        assertEquals(before, card())
    }

    // A bot plays my seat: "Take back control" is a real button right above my row (portrait) or just left of
    // it (wide landscape), clear of the hand and the trick, and a tap asks for my seat back.
    @Test
    fun takeBackControlSitsAtMySeatAndTaps() {
        var taps = 0
        var size by mutableStateOf(411 to 891)
        val table = playing().copy(
            viewerRole = "lazyWatcher",
            currentTrick = listOf(PlayedCardEntry(2, Card(Suit.HEARTS, Rank.ACE))),
        )
        composeRule.setContent {
            BabTheme {
                Box(modifier = Modifier.requiredSize(width = size.first.dp, height = size.second.dp)) {
                    TestGameScreen(table, onTakeBackControl = { taps++ })
                }
            }
        }
        for ((i, wh) in listOf(411 to 891, 891 to 411, 800 to 1280).withIndex()) {
            composeRule.runOnIdle { size = wh }
            composeRule.mainClock.advanceTimeBy(1_000L)
            val button = composeRule.onNodeWithTag("take_back_button", useUnmergedTree = true)
            button.assertIsDisplayed().assertHasClickAction().assertIsEnabled()
                .assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Button))
            val bar = composeRule.onNodeWithTag("take_back_bar").getUnclippedBoundsInRoot()
            val card = composeRule.onNodeWithContentDescription("played by bob", substring = true).getUnclippedBoundsInRoot()
            assertTrue("$wh: trick card $card clear of the bar $bar", !bar.overlaps(card))
            button.performClick()
            composeRule.runOnIdle { assertEquals("$wh", i + 1, taps) }
        }
    }

    // Landscape phones with a big font: the score bar's lines push the trick down onto the bar's line. The bar
    // goes past the trick cards and my dealer chip, stays one button high, and (the button alone, sent: its widest) is no wider
    // than TableChromeLayout.takeBackButtonWidth, which places it.
    @Test
    fun takeBackControlClearsALowTrickAtABigFont() {
        var case by mutableStateOf(Triple(891, 411, 2f))
        val table = playing().copy(
            viewerRole = "lazyWatcher",
            takingBackControl = true,
            currentTrick = listOf(PlayedCardEntry(2, Card(Suit.HEARTS, Rank.ACE)), PlayedCardEntry(3, Card(Suit.HEARTS, Rank.KING))),
        )
        composeRule.setContent {
            val (w, h, font) = case
            val cfg = LocalConfiguration.current
            // The whole pane on screen: a smaller density, the same dp layout
            val k = minOf(1f, cfg.screenWidthDp / w.toFloat(), (cfg.screenHeightDp - 40f) / h)
            CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density * k, font)) {
                BabTheme {
                    Box(modifier = Modifier.requiredSize(width = w.dp, height = h.dp).testTag("pane")) { TestGameScreen(table) }
                }
            }
        }
        for (c in listOf(Triple(891, 411, 2f), Triple(914, 411, 1.5f), Triple(640, 360, 1f))) {
            composeRule.runOnIdle { case = c }
            composeRule.mainClock.advanceTimeBy(1_000L)
            val pane = composeRule.onNodeWithTag("pane").getUnclippedBoundsInRoot()
            val k = (pane.right - pane.left) / c.first.dp
            val bar = composeRule.onNodeWithTag("take_back_bar").getUnclippedBoundsInRoot()
            for (who in listOf("bob", "cat")) {
                val card = composeRule.onNodeWithContentDescription("played by $who", substring = true).getUnclippedBoundsInRoot()
                assertTrue("$c: $who's card $card clear of the bar $bar", !bar.overlaps(card))
            }
            // I dealt: my "D" chip is clear of the bar (at the hand's right end when the bar takes the left)
            val chip = composeRule.onNodeWithTag("my_dealer_chip", useUnmergedTree = true).getUnclippedBoundsInRoot()
            assertTrue("$c: my dealer chip $chip clear of the bar $bar", !bar.overlaps(chip))
            assertTrue("$c: one button high: $bar", (bar.bottom - bar.top) / k <= 52.dp)
            val alone = composeRule.onAllNodesWithText(TAKE_BACK_CAPTION, useUnmergedTree = true).fetchSemanticsNodes().isEmpty()
            if (alone) {
                val width = ((bar.right - bar.left) / k).value
                assertTrue("$c: $width dp within ${TableChromeLayout.takeBackButtonWidth(c.third)}", width <= TableChromeLayout.takeBackButtonWidth(c.third))
            }
        }
    }

    // Sent: the button waits (disabled, "Sending") until the seat turns human or the wait ends.
    @Test
    fun takeBackControlShowsProgressWhileSent() {
        composeRule.setContent {
            BabTheme {
                Box(modifier = Modifier.requiredSize(width = 411.dp, height = 891.dp)) {
                    TestGameScreen(playing().copy(viewerRole = "lazyWatcher", takingBackControl = true))
                }
            }
        }
        composeRule.onNodeWithTag("take_back_button", useUnmergedTree = true)
            .assertIsNotEnabled()
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Sending"))
    }

    @Test
    fun m11AssistOverlayShowsBothRuleTipAboveAndBotAdviceBelow() {
        val table = TableState(
            gameId = "g-m11",
            mode = GameMode.CLASSIC,
            phase = GamePhase.BIDDING,
            activeTip = AssistHint(
                source = "tutorial",
                kind = "tip",
                headline = "Bidding",
                reasons = listOf("Pick how many tricks you expect to win."),
            ),
            activeHint = AssistHint(
                source = "help",
                kind = "bid",
                turnKey = "1|BIDDING|1|0|0",
                headline = "Bid 4",
                reasons = listOf("Strong trump length"),
            ),
        )
        composeRule.setContent {
            BabTheme {
                com.babonline.android.ui.game.AssistColumnOverlay(
                    table = table,
                    onDismissHint = {},
                    onDismissTip = {},
                )
            }
        }
        val tipBounds = composeRule.onNodeWithText("Bidding").assertIsDisplayed().getUnclippedBoundsInRoot()
        val hintBounds = composeRule.onNodeWithText("Bid 4").assertIsDisplayed().getUnclippedBoundsInRoot()
        assertTrue(
            "M11: Tutorial tip (${tipBounds.top}) must appear above Bot Advice (${hintBounds.top})",
            tipBounds.top < hintBounds.top,
        )
    }

    @Test
    fun updateRequiredScreenShowsFallbackSelectableUrlWhenNoStoreOrBrowser() {
        val notice = com.babonline.android.store.UpdateRequiredNotice(
            message = "Update required. Please update BAB Online in Google Play.",
            url = "https://play.google.com/store/apps/details?id=com.babonline.android",
        )
        composeRule.setContent {
            BabTheme {
                com.babonline.android.ui.components.UpdateRequiredScreen(
                    req = notice,
                    onOpenStore = { false },
                )
            }
        }
        composeRule.onNodeWithText("Update BAB Online").assertIsDisplayed()
        composeRule.onNodeWithText(notice.message).assertIsDisplayed()
        composeRule.onNodeWithText(notice.url).assertDoesNotExist()
        composeRule.onNodeWithText("Update Now").performClick()
        composeRule.onNodeWithText(notice.url).assertIsDisplayed()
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
