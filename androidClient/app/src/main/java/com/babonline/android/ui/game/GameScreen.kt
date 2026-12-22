package com.babonline.android.ui.game

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Chat
import androidx.compose.material.icons.automirrored.filled.ExitToApp
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Lightbulb
import androidx.compose.material.icons.filled.School
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.traversalIndex
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import com.babonline.android.model.*
import com.babonline.android.store.LeaveKind
import com.babonline.android.store.LeaveOutcomeCalculator
import com.babonline.android.store.VoiceUiState
import com.babonline.android.table.AssistSlot
import com.babonline.android.table.CardTableSurface
import com.babonline.android.table.TableChromeLayout
import com.babonline.android.table.TableLayoutSolver
import com.babonline.android.table.TablePoint
import com.babonline.android.table.TableRect
import com.babonline.android.table.TrickReview
import com.babonline.android.table.showBidBoxes
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import kotlinx.coroutines.delay

@Composable
fun GameScreen(
    table: TableState,
    myUsername: String?,
    blockedUsers: Set<String>,
    hasPlayAgainLobby: Boolean,
    tournamentCut: CutForABuckState? = null,
    soundEnabled: Boolean,
    voice: VoiceUiState,
    onDrawCard: () -> Unit,
    onSubmitBid: (String) -> Unit,
    onPlayCard: (Card) -> Unit,
    onIllegalCardTap: (String) -> Unit,
    onAskHelp: () -> Unit,
    onToggleTutorial: (Boolean) -> Unit,
    onDismissHint: () -> Unit,
    onDismissTip: () -> Unit,
    onSendChat: (String) -> Unit,
    onTakeBackControl: () -> Unit,
    onLeaveGame: () -> Unit,
    onReturnFromGameEnd: () -> Unit,
    onForceResign: (Int) -> Unit,
    onDismissIdleOffer: (Int) -> Unit,
    onWatchHand: (Int?) -> Unit,
    onToggleSound: () -> Unit,
    onToggleVoiceMute: () -> Unit,
    onOpenVoicePanel: () -> Unit,
    onInspectUser: (String) -> Unit,
    onReportUser: (String, String?) -> Unit,
    onBlockUser: (String) -> Unit,
    onRetrySnapshot: () -> Unit,
    onVerifyLeaveOutcome: () -> Unit = {},
    onLogOpenChanged: (Boolean) -> Unit,
    onEffectDone: (Long) -> Unit,
    onBubbleExpired: (Long) -> Unit,
) {
    var logDrawerOpen by remember { mutableStateOf(false) }
    var scorecardOpen by remember { mutableStateOf(false) }
    var leaveDialogOpen by remember { mutableStateOf(false) }
    var tutorialConfirmOpen by remember { mutableStateOf(false) }
    var openTrickReview by remember { mutableStateOf<TrickReview.Key?>(null) }

    // Auto-close trick review when a new trick is won, a new hand is dealt, the game ends,
    // the viewer changes who they watch, or the log drawer opens.
    val trickReviewSignature = remember(table) { TrickReview.Signature.from(table) }
    LaunchedEffect(trickReviewSignature) {
        openTrickReview = null
    }
    LaunchedEffect(logDrawerOpen) {
        if (logDrawerOpen) openTrickReview = null
    }

    // Auto-close sliding log drawer when game ends so Back isn't swallowed by a hidden drawer (`table-6`).
    LaunchedEffect(table.phase) {
        if (table.phase == GamePhase.ENDED) {
            logDrawerOpen = false
        }
    }

    // Request a verifying snapshot whenever Leave is open and UNSURE (including if partner goes /lazy or a snapshot resets verification, r3-tests-6).
    val currentLeaveOutcome = remember(table, myUsername) {
        LeaveOutcomeCalculator.compute(table, myUsername, verified = table.leaveOutcomeVerified)
    }
    LaunchedEffect(leaveDialogOpen, currentLeaveOutcome.kind, table.leaveOutcomeVerified) {
        if (leaveDialogOpen && !table.leaveOutcomeVerified && currentLeaveOutcome.kind == LeaveKind.UNSURE) {
            onVerifyLeaveOutcome()
        }
    }

    BackHandler {
        when {
            openTrickReview != null -> openTrickReview = null
            logDrawerOpen -> logDrawerOpen = false
            table.phase == GamePhase.ENDED -> onReturnFromGameEnd()
            else -> leaveDialogOpen = true
        }
    }

    BoxWithConstraints(modifier = Modifier.fillMaxSize().background(BabPalette.FeltEdge)) {
        val density = LocalDensity.current
        val layoutDir = LocalLayoutDirection.current
        val totalWidthDp = maxWidth.value
        val totalHeightDp = maxHeight.value
        val dockLog = TableLayoutSolver.shouldDockLog(totalWidthDp, totalHeightDp)
        val tableWidthDp = if (dockLog) totalWidthDp - 320f else totalWidthDp

        var measuredScoreBarHeightDp by remember { mutableFloatStateOf(0f) }
        val statusTopDp = with(density) { WindowInsets.statusBars.getTop(density).toDp().value }
        val navBottomDp = with(density) { WindowInsets.navigationBars.getBottom(density).toDp().value }
        val cutoutLeftDp = with(density) { WindowInsets.displayCutout.getLeft(density, layoutDir).toDp().value }
        val cutoutRightDp = with(density) { WindowInsets.displayCutout.getRight(density, layoutDir).toDp().value }
        val navLeftDp = with(density) { WindowInsets.navigationBars.getLeft(density, layoutDir).toDp().value }
        val navRightDp = with(density) { WindowInsets.navigationBars.getRight(density, layoutDir).toDp().value }
        val leftSafeDp = maxOf(cutoutLeftDp, navLeftDp)
        val rightSafeDp = maxOf(cutoutRightDp, navRightDp)
        val effectiveScoreBarDp = if (measuredScoreBarHeightDp > 0f) measuredScoreBarHeightDp else (statusTopDp + 72f)

        LaunchedEffect(logDrawerOpen, dockLog) {
            onLogOpenChanged(logDrawerOpen || dockLog)
        }

        val isPlainSpectator = table.isPureSpectator && table.shoulderPosition == null
        // By the phase, not the cards left: the trick must not move when the last card is played
        val pillHasRowBelow = (table.myPosition ?: table.shoulderPosition) != null &&
            (table.phase == GamePhase.BIDDING || table.phase == GamePhase.PLAYING)
        // My seat while a bot plays it: "Take back control" in the pill's place, against my row
        val showTakeBack = table.showTakeBackControl
        val bottomPillUp = table.isPureSpectator || showTakeBack
        var measuredPillHeightDp by remember { mutableFloatStateOf(58f) }
        val pillOverRowDp = if (bottomPillUp && pillHasRowBelow) measuredPillHeightDp else 0f
        val layout = remember(tableWidthDp, totalHeightDp, table.mode, effectiveScoreBarDp, statusTopDp, navBottomDp, leftSafeDp, rightSafeDp, isPlainSpectator, pillOverRowDp) {
            TableLayoutSolver.compute(
                paneWidthDp = tableWidthDp,
                paneHeightDp = totalHeightDp,
                mode = table.mode,
                scoreBarHeightDp = effectiveScoreBarDp,
                topInsetDp = statusTopDp,
                bottomInsetDp = navBottomDp,
                leftInsetDp = leftSafeDp,
                rightInsetDp = rightSafeDp,
                isPlainSpectator = isPlainSpectator,
                bottomPillDp = pillOverRowDp,
            )
        }
        val fontScale = density.fontScale
        val seatHasMic = voice.isActive && !table.isPureSpectator
        val handCount = table.displayedHandForRender.size
        val iDealtThisHand = pillHasRowBelow && table.dealer == table.myPosition && handCount > 0
        val pillSlot = if (showTakeBack) {
            val dealerChip = if (iDealtThisHand) TableChromeLayout.myDealerChip(layout, handCount) else null
            TableChromeLayout.takeBackSlot(layout, table.mode, pillHasRowBelow, seatHasMic, navBottomDp, fontScale, dealerChip)
        } else {
            TableChromeLayout.pillSlot(
                layout, table.mode, table.isPureSpectator, pillHasRowBelow, seatHasMic, navBottomDp, fontScale,
            )
        }
        val pillRect = if (bottomPillUp) {
            val top = layout.paneHeight - pillSlot.bottomPad - measuredPillHeightDp
            TableRect(pillSlot.left, top, pillSlot.right - pillSlot.left, measuredPillHeightDp)
        } else null
        val myBidBox = TableChromeLayout.myBidBox(layout, pillRect?.top)
        // My dealer chip moves to the hand's right end where "Take back control" takes its place
        val myDealerChip = if (showTakeBack && iDealtThisHand) {
            TableChromeLayout.myDealerChipBeside(
                layout, handCount, pillSlot, TableChromeLayout.myRow(layout, table.mode, false, seatHasMic, fontScale),
            )
        } else null

        val fullModalCoveringTable = (table.phase == GamePhase.ENDED && table.gameEnd != null) || table.unreadableReason != null

        val bottomSeatPosForPile = table.myPosition ?: table.shoulderPosition
        val iAmDealerForPile = bottomSeatPosForPile != null && table.dealer == bottomSeatPosForPile && !isPlainSpectator
        val trickPileRect = remember(layout, table.mode, isPlainSpectator, iAmDealerForPile, table.tricks, table.teamBids, table.seats, table.handSize) {
            TableChromeLayout.trickPileRect(
                layout = layout,
                mode = table.mode,
                isPlainSpectator = isPlainSpectator,
                iAmDealer = iAmDealerForPile,
                maxSlots = TrickReview.maxPileSlots(table),
            )
        }
        val trickPileHitRect = remember(layout, trickPileRect, isPlainSpectator) {
            TableChromeLayout.trickPileHitRect(layout, trickPileRect, isPlainSpectator)
        }
        val reviewableCount = remember(table) { TrickReview.reviewable(table).size }
        val trickReviewPlace = remember(layout, table.mode, trickPileHitRect, handCount, reviewableCount, fontScale, isPlainSpectator, seatHasMic, openTrickReview) {
            if (openTrickReview == null || reviewableCount == 0) {
                null
            } else {
                TableChromeLayout.trickReviewPlace(
                    layout = layout,
                    mode = table.mode,
                    pile = trickPileHitRect,
                    handCount = handCount,
                    arrows = reviewableCount > 1,
                    fontScale = fontScale,
                    isPlainSpectator = isPlainSpectator,
                    hasMic = seatHasMic,
                )
            }
        }
        val latestOpenTrickReview by rememberUpdatedState(openTrickReview)
        val latestPileHitRect by rememberUpdatedState(trickPileHitRect)
        val latestTrickCardRect by rememberUpdatedState(trickReviewPlace?.rect)

        Row(
            modifier = Modifier
                .fillMaxSize()
                // Watch for any touch down outside the open trick review card and pile without consuming it,
                // so hand cards still lift/play, seats open profiles, and buttons work in one tap.
                .pointerInput(Unit) {
                    awaitPointerEventScope {
                        while (true) {
                            val event = awaitPointerEvent(PointerEventPass.Initial)
                            if (latestOpenTrickReview != null && event.type == PointerEventType.Press) {
                                val pos = event.changes.firstOrNull { it.pressed && !it.previousPressed }?.position
                                if (pos != null) {
                                    val ptDp = TablePoint(pos.x / this@pointerInput.density, pos.y / this@pointerInput.density)
                                    val insideKeep = latestPileHitRect.contains(ptDp) ||
                                        (latestTrickCardRect?.contains(ptDp) == true)
                                    if (!insideKeep) {
                                        openTrickReview = null
                                    }
                                }
                            }
                        }
                    }
                },
        ) {
            // Table Pane
            Box(modifier = Modifier.weight(1f).fillMaxHeight()) {
                // Underlying table + chrome (clear all descendant semantics when GameEnd or UnreadableTable modal covers it, r4-ui-3)
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .then(if (fullModalCoveringTable) Modifier.clearAndSetSemantics {} else Modifier),
                ) {
                val showPlayHelpBulb = table.myTurnToPlay && table.mode == GameMode.CLASSIC
                // 1. Interactive felt + seats + tricks + flat hand (D1-D5, D7, D8)
                CardTableSurface(
                    table = table,
                    layout = layout,
                    voice = voice,
                    onPlayCard = onPlayCard,
                    onIllegalCardTap = onIllegalCardTap,
                    onTapSeat = { pos ->
                        if (table.isPureSpectator && table.tournamentId == null) {
                            onWatchHand(pos)
                        } else {
                            table.seats[pos]?.let { s -> onInspectUser(s.ownerName) }
                        }
                    },
                    onToggleVoiceMute = onToggleVoiceMute,
                    onOpenVoicePanel = onOpenVoicePanel,
                    showPlayHelpBulb = showPlayHelpBulb,
                    myBidBox = myBidBox,
                    myDealerChip = myDealerChip,
                    onEffectDone = onEffectDone,
                    onBubbleExpired = onBubbleExpired,
                )

                // 2. Top Score Bar (measured dynamically so top seat and corner chrome never overlap)
                ScoreBar(
                    table = table,
                    onOpenScorecard = { scorecardOpen = true },
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .onSizeChanged { size ->
                            measuredScoreBarHeightDp = with(density) { size.height.toDp().value }
                        }
                        .zIndex(300f),
                )

                // 3. Top-left Exit pill + Spectator badge
                val chromeTopDp = (effectiveScoreBarDp + 8f).dp
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier
                        .align(Alignment.TopStart)
                        .padding(top = chromeTopDp, start = (leftSafeDp + 10f).dp)
                        .zIndex(310f),
                ) {
                    if (table.phase != GamePhase.ENDED) {
                        Surface(
                            onClick = { leaveDialogOpen = true },
                            color = BabPalette.Surface1.copy(alpha = 0.85f),
                            shape = RoundedCornerShape(BabRadius.pill),
                            border = BorderStroke(1.dp, BabPalette.LineStrong),
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                            ) {
                                Icon(Icons.AutoMirrored.Filled.ExitToApp, null, tint = BabPalette.TextPrimary, modifier = Modifier.size(16.dp))
                                Text("Exit", color = BabPalette.TextPrimary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }

                    SpectatorBadgeChip(
                        table = table,
                        voice = voice,
                        myUsername = myUsername,
                        onInspectUser = onInspectUser,
                    )
                }

                // 4. D6: Top-right controls — Chat (Game Log) FIRST, then Tutorial cap below it.
                // Voice mic now lives in MySeatRow (D4) for seated players; voice-enabled pure spectators keep it here.
                val useHorizontalControls = layout.isCompactHeight && !layout.isCompactWidth
                val narrowSplitScreen = layout.isCompactHeight && layout.isCompactWidth
                val ctrlBtnSize = when {
                    narrowSplitScreen -> 36.dp
                    layout.isCompactHeight -> 40.dp
                    else -> 44.dp
                }
                val ctrlIconSize = if (narrowSplitScreen) 18.dp else 20.dp

                val chatLogButton: @Composable () -> Unit = {
                    if (!dockLog) {
                        Box {
                            Surface(
                                onClick = { logDrawerOpen = !logDrawerOpen },
                                color = BabPalette.Surface1.copy(alpha = 0.88f),
                                shape = CircleShape,
                                border = BorderStroke(1.dp, BabPalette.LineStrong),
                                modifier = Modifier.size(ctrlBtnSize),
                            ) {
                                Box(contentAlignment = Alignment.Center) {
                                    Icon(
                                        imageVector = if (logDrawerOpen) Icons.Default.Close else Icons.AutoMirrored.Filled.Chat,
                                        contentDescription = "Game Log",
                                        tint = BabPalette.TextPrimary,
                                        modifier = Modifier.size(ctrlIconSize),
                                    )
                                }
                            }
                            if (table.unreadLogCount > 0 && !logDrawerOpen) {
                                Box(
                                    contentAlignment = Alignment.Center,
                                    modifier = Modifier
                                        .align(Alignment.TopEnd)
                                        .size(18.dp)
                                        .clip(CircleShape)
                                        .background(BabPalette.DangerSolid),
                                ) {
                                    Text(
                                        text = if (table.unreadLogCount > 9) "9+" else "${table.unreadLogCount}",
                                        color = BabPalette.TextPrimary,
                                        fontSize = 10.sp,
                                        fontWeight = FontWeight.Bold,
                                    )
                                }
                            }
                        }
                    }
                }

                val tutorialCapButton: @Composable () -> Unit = {
                    if (!table.isPureSpectator && table.mode == GameMode.CLASSIC && table.phase != GamePhase.ENDED) {
                        val tutOn = table.assistState.tutorial
                        Surface(
                            onClick = {
                                if (tutOn) {
                                    onToggleTutorial(false)
                                } else if (table.assistState.assisted || table.hasNativeBot) {
                                    onToggleTutorial(true)
                                } else {
                                    tutorialConfirmOpen = true
                                }
                            },
                            color = BabPalette.Surface1.copy(alpha = 0.88f),
                            shape = CircleShape,
                            border = BorderStroke(if (tutOn) 2.dp else 1.dp, if (tutOn) BabPalette.Primary else BabPalette.LineStrong),
                            modifier = Modifier.size(ctrlBtnSize),
                        ) {
                            Box(contentAlignment = Alignment.Center) {
                                Icon(
                                    Icons.Default.School,
                                    contentDescription = if (tutOn) "Tutorial On" else "Turn on Tutorial",
                                    tint = if (tutOn) BabPalette.Primary else BabPalette.TextSecondary,
                                    modifier = Modifier.size(ctrlIconSize),
                                )
                            }
                        }
                    }
                }

                val spectatorVoiceButton: @Composable () -> Unit = {
                    if (voice.isActive && table.isPureSpectator) {
                        VoiceMuteButton(
                            voice = voice,
                            onToggleMute = onToggleVoiceMute,
                            onLongPressOpenPanel = onOpenVoicePanel,
                        )
                    }
                }

                if (useHorizontalControls) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(top = chromeTopDp, end = (rightSafeDp + 10f).dp)
                            .zIndex(310f),
                    ) {
                        if (showPlayHelpBulb) {
                            Surface(
                                onClick = onAskHelp,
                                color = BabPalette.Surface2,
                                shape = CircleShape,
                                border = BorderStroke(1.dp, BabPalette.Gold.copy(alpha = 0.75f)),
                                modifier = Modifier.size(40.dp),
                            ) {
                                Box(contentAlignment = Alignment.Center) {
                                    Icon(Icons.Default.Lightbulb, contentDescription = "Ask a bot for advice", tint = BabPalette.Gold, modifier = Modifier.size(20.dp))
                                }
                            }
                        }
                        spectatorVoiceButton()
                        tutorialCapButton()
                        chatLogButton()
                    }
                } else {
                    Column(
                        horizontalAlignment = Alignment.End,
                        verticalArrangement = Arrangement.spacedBy(if (narrowSplitScreen) 4.dp else 8.dp),
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(top = chromeTopDp, end = (rightSafeDp + 10f).dp)
                            .zIndex(310f),
                    ) {
                        chatLogButton()
                        tutorialCapButton()
                        spectatorVoiceButton()
                    }
                }

                // 5. Floating /help lightbulb during play turn (bottom-right above hand, beside fixed MySeatRow slot, r5-sheets-9)
                if (showPlayHelpBulb && !useHorizontalControls) {
                    Surface(
                        onClick = onAskHelp,
                        color = BabPalette.Surface2,
                        shape = CircleShape,
                        border = BorderStroke(1.dp, BabPalette.Gold.copy(alpha = 0.75f)),
                        shadowElevation = 6.dp,
                        modifier = Modifier
                            .align(Alignment.BottomEnd)
                            .padding(end = (rightSafeDp + 14f).dp, bottom = (navBottomDp + layout.handCardHeight + 16f).dp)
                            .size(42.dp)
                            .zIndex(320f),
                    ) {
                        Box(contentAlignment = Alignment.Center) {
                            Icon(Icons.Default.Lightbulb, contentDescription = "Ask a bot for advice", tint = BabPalette.Gold, modifier = Modifier.size(22.dp))
                        }
                    }
                }

                // 6. Disconnect / Idle Banner
                DisconnectBannerOverlay(
                    table = table,
                    onForceResign = onForceResign,
                    onDismissIdleOffer = onDismissIdleOffer,
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .padding(top = (effectiveScoreBarDp + 56f).dp)
                        .zIndex(330f),
                )

                // 7. Bid Overlay (my bid turn [including pending submit] OR over-the-shoulder watched seat's bid turn)
                val showMyBid = table.showMyBidSheet
                val showWatchedBid = table.isPureSpectator &&
                    table.shoulderPosition != null &&
                    table.phase == GamePhase.BIDDING &&
                    table.currentTurn == table.shoulderPosition
                val anyBidVisible = showMyBid || showWatchedBid

                var measuredBidSheetHeightDp by remember { mutableFloatStateOf(0f) }
                if (anyBidVisible) {
                    BidOverlay(
                        table = table,
                        readOnlyWatchedName = if (showWatchedBid) table.seats[table.shoulderPosition]?.ownerName ?: "Player" else null,
                        isCompactHeight = layout.isCompactHeight,
                        onSubmitBid = onSubmitBid,
                        onAskHelp = onAskHelp,
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            // Use explicit navBottomDp + leftSafeDp/rightSafeDp so 3-button landscape nav bar is never counted twice (r5-sheets-9)
                            .padding(
                                top = chromeTopDp,
                                start = leftSafeDp.dp,
                                end = rightSafeDp.dp,
                                bottom = (navBottomDp + layout.handCardHeight + TableChromeLayout.bidSheetBottomGap(layout)).dp,
                            )
                            .onSizeChanged { size ->
                                measuredBidSheetHeightDp = with(density) { size.height.toDp().value }
                            }
                            .zIndex(350f),
                    )
                }

                // 8. Assist & Tutorial floating cards: see TableChromeLayout.assistSlot
                if (table.activeHint != null || table.activeTip != null) {
                    val bidSheet = if (anyBidVisible) {
                        val sheetH = measuredBidSheetHeightDp.takeIf { it > 0f }
                            ?: TableChromeLayout.estimatedBidSheetHeight(layout, table.handSize, fontScale)
                        TableChromeLayout.bidSheet(layout, navBottomDp, sheetH)
                    } else null
                    val bottomSeatBid = (table.myPosition ?: table.shoulderPosition)?.let { table.seats[it]?.bid }
                    val showMyBidBox = table.showBidBoxes && bottomSeatBid != null
                    val handCount = table.displayedHandForRender.size
                    val sideNameChars = table.seats.values.maxOfOrNull { it.username.length } ?: 0
                    val assistSlot = remember(
                        layout, table.mode, effectiveScoreBarDp, navBottomDp, fontScale, handCount, bidSheet, showMyBidBox,
                        myBidBox, pillRect, table.isPureSpectator, seatHasMic, table.spectatorCount > 0, sideNameChars,
                    ) {
                        TableChromeLayout.assistSlot(
                            layout = layout,
                            mode = table.mode,
                            scoreBarDp = effectiveScoreBarDp,
                            navBottomDp = navBottomDp,
                            fontScale = fontScale,
                            handCount = handCount,
                            bidSheet = bidSheet,
                            myBidBox = myBidBox.takeIf { showMyBidBox },
                            pill = pillRect,
                            isPureSpectator = table.isPureSpectator,
                            hasMic = seatHasMic,
                            hasSpectatorChip = table.spectatorCount > 0,
                            sideNameChars = sideNameChars,
                        )
                    }
                    Box(
                        contentAlignment = when (assistSlot.align) {
                            AssistSlot.Align.TOP -> Alignment.TopCenter
                            AssistSlot.Align.CENTER -> Alignment.Center
                            AssistSlot.Align.BOTTOM -> Alignment.BottomCenter
                        },
                        modifier = Modifier
                            .offset(x = assistSlot.rect.left.dp, y = assistSlot.rect.top.dp)
                            .size(width = assistSlot.rect.width.dp, height = assistSlot.rect.height.dp)
                            .zIndex(360f),
                    ) {
                        AssistColumnOverlay(
                            table = table,
                            onDismissHint = onDismissHint,
                            onDismissTip = onDismissTip,
                            docked = assistSlot.docked,
                            tight = assistSlot.tight,
                        )
                    }
                }

                // 9. Spectator pill, or "Take back control" at my seat: never over the mic or my seat row
                // (TableChromeLayout.pillSlot / takeBackSlot)
                if (bottomPillUp) {
                    Box(
                        contentAlignment = if (pillSlot.alignEnd) Alignment.BottomEnd else Alignment.BottomCenter,
                        modifier = Modifier
                            .align(Alignment.BottomStart)
                            .padding(start = pillSlot.left.dp, bottom = pillSlot.bottomPad.dp)
                            .width((pillSlot.right - pillSlot.left).coerceAtLeast(48f).dp)
                            .zIndex(345f),
                    ) {
                        val measurePill = Modifier.onSizeChanged { size ->
                            measuredPillHeightDp = with(density) { size.height.toDp().value }
                        }
                        if (showTakeBack) {
                            TakeBackControlBar(
                                busy = table.takingBackControl,
                                style = TableChromeLayout.takeBackStyle(layout, pillSlot, fontScale),
                                onTakeBack = onTakeBackControl,
                                modifier = measurePill,
                            )
                        } else {
                            BottomSpectatorPill(
                                table = table,
                                voice = voice,
                                onTableView = { onWatchHand(null) },
                                onInspectUser = onInspectUser,
                                compact = layout.isCompactHeight && pillHasRowBelow,
                                modifier = measurePill,
                            )
                        }
                    }
                }

                // 9b. Won-trick review layer (tap / slide on the pile; non-modal card next to the pile)
                TrickReviewLayer(
                    table = table,
                    pileRect = trickPileRect,
                    pileHitRect = trickPileHitRect,
                    openKey = openTrickReview,
                    place = trickReviewPlace,
                    onOpenKeyChange = { openTrickReview = it },
                    modifier = Modifier.zIndex(370f),
                )

                // 10. Draw Phase Overlay
                if (table.phase == GamePhase.DRAWING) {
                    DrawPhaseOverlay(
                        table = table,
                        onDrawCard = onDrawCard,
                        modifier = Modifier.zIndex(400f),
                    )
                }
                } // end underlying table + chrome box (hidden from TalkBack behind GameEnd/UnreadableTable)

                // 10b. TalkBack's announcer: above everything, or it is covered and dropped from the accessibility tree,
                // and outside the box above, which is silent behind a modal (the last hand's score still has to be heard).
                TableAnnouncerNode(table = table, modifier = Modifier.zIndex(2000f))

                // 11. Game End Overlay (always above chrome, score bar, banners, and pills)
                if (table.phase == GamePhase.ENDED && table.gameEnd != null) {
                    GameEndOverlay(
                        table = table,
                        hasPlayAgainLobby = hasPlayAgainLobby,
                        onReturn = onReturnFromGameEnd,
                        tournamentCut = tournamentCut,
                        myUsername = myUsername.orEmpty(),
                        modifier = Modifier.zIndex(600f),
                    )
                }

                // 12. Sliding Game Log Drawer (phone / compact)
                if (!dockLog && logDrawerOpen) {
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .background(BabPalette.Scrim.copy(alpha = 0.45f))
                            .zIndex(500f),
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .clickable { logDrawerOpen = false },
                        )
                        GameLogPanel(
                            table = table,
                            blockedUsers = blockedUsers,
                            myUsername = myUsername,
                            soundEnabled = soundEnabled,
                            showCloseButton = true,
                            onToggleSound = onToggleSound,
                            onClose = { logDrawerOpen = false },
                            onSendChat = onSendChat,
                            onInspectUser = onInspectUser,
                            onReportUser = onReportUser,
                            onBlockUser = onBlockUser,
                            modifier = Modifier
                                .align(Alignment.CenterEnd)
                                .width((totalWidthDp * 0.82f).coerceAtMost(330f).dp),
                        )
                    }
                }

                // 13. Unreadable table error modal (always topmost over draw/bid/chrome)
                if (table.unreadableReason != null) {
                    UnreadableTableOverlay(
                        reason = table.unreadableReason,
                        retrying = table.snapshotRetryCount in 1..2 && table.unreadableReason.startsWith("Reloading"),
                        onRetry = onRetrySnapshot,
                        onLeave = onLeaveGame,
                        modifier = Modifier.zIndex(650f),
                    )
                }
            }

            // Docked right Game Log panel on wide tablets / unfolded foldables
            if (dockLog) {
                GameLogPanel(
                    table = table,
                    blockedUsers = blockedUsers,
                    myUsername = myUsername,
                    soundEnabled = soundEnabled,
                    showCloseButton = false,
                    onToggleSound = onToggleSound,
                    onClose = {},
                    onSendChat = onSendChat,
                    onInspectUser = onInspectUser,
                    onReportUser = onReportUser,
                    onBlockUser = onBlockUser,
                    modifier = Modifier.width(320.dp),
                )
            }
        }
    }

    if (scorecardOpen) {
        ScorecardSheet(table = table, onDismiss = { scorecardOpen = false })
    }

    if (leaveDialogOpen) {
        val outcome = LeaveOutcomeCalculator.compute(table, myUsername, verified = table.leaveOutcomeVerified)
        AlertDialog(
            onDismissRequest = { leaveDialogOpen = false },
            containerColor = BabPalette.Surface1,
            title = { Text(outcome.title, color = BabPalette.TextPrimary) },
            text = { Text(outcome.message, color = BabPalette.TextSecondary) },
            confirmButton = {
                Button(
                    onClick = {
                        leaveDialogOpen = false
                        onLeaveGame()
                    },
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (outcome.isDestructive) BabPalette.DangerSolid else BabPalette.Primary,
                        contentColor = if (outcome.isDestructive) BabPalette.TextPrimary else BabPalette.TextOnPrimary,
                    ),
                ) {
                    Text(outcome.confirmLabel, fontWeight = FontWeight.Bold)
                }
            },
            dismissButton = {
                TextButton(onClick = { leaveDialogOpen = false }) {
                    Text("Stay", color = BabPalette.TextSecondary)
                }
            },
        )
    }

    if (tutorialConfirmOpen) {
        AlertDialog(
            onDismissRequest = { tutorialConfirmOpen = false },
            containerColor = BabPalette.Surface1,
            title = { Text("Turn on the tutorial?", color = BabPalette.TextPrimary) },
            text = {
                Text(
                    "You'll get live rule tips and bot advice during the hand. Because it uses bot advice, a win in this game will count in your bot-assisted stats rather than the human leaderboard.",
                    color = BabPalette.TextSecondary,
                )
            },
            confirmButton = {
                Button(
                    onClick = {
                        tutorialConfirmOpen = false
                        onToggleTutorial(true)
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = BabPalette.Primary, contentColor = BabPalette.TextOnPrimary),
                ) {
                    Text("Turn On", fontWeight = FontWeight.Bold)
                }
            },
            dismissButton = {
                TextButton(onClick = { tutorialConfirmOpen = false }) { Text("Cancel", color = BabPalette.TextSecondary) }
            },
        )
    }
}

/**
 * Always composed: TalkBack hears only a change of a node that was there before. The text stays until
 * the next news, and it comes last in the reading order.
 */
@Composable
internal fun TableAnnouncerNode(table: TableState, modifier: Modifier = Modifier) {
    val announcer = remember { TableAnnouncer() }
    var spoken by remember { mutableStateOf("") }
    LaunchedEffect(table.gameId, table.log.lastOrNull()?.id, TableAnnouncer.turnPrompt(table), table.dealSeq, table.trickNumber) {
        if (announcer.update(table)) {
            // Compose reports changes every 100 ms and drops the texts between: news that comes together is one text
            delay(150L)
            spoken = announcer.take()
        }
    }
    Box(
        modifier = modifier
            .size(1.dp)
            .testTag("table_announcer")
            .semantics {
                liveRegion = LiveRegionMode.Polite
                contentDescription = spoken
                traversalIndex = 1f
            },
    )
}
