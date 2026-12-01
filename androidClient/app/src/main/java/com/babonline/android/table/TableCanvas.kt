package com.babonline.android.table

import androidx.compose.animation.core.*
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Lightbulb
import androidx.compose.material.icons.filled.School
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import com.babonline.android.model.*
import com.babonline.android.rules.BidRules
import com.babonline.android.rules.CardLegality
import com.babonline.android.store.VoiceUiState
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import com.babonline.android.theme.seatAccentColor
import com.babonline.android.ui.components.BabAvatar
import com.babonline.android.ui.components.BundledAssetImage
import com.babonline.android.ui.game.VoiceMuteButton
import kotlinx.coroutines.delay
import java.util.Locale
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * Interactive native Jetpack Compose card table rendering BAB Online's felt, seats
 * with horseshoe trick pips (D1), opponent card-back fans (D2), outlined bid bubbles (D3),
 * compact my-seat row above the hand (D4), unlabelled outlined trick tracks (D5),
 * high side seats (D7), and straight flat horizontal hand row (D8).
 */
@Composable
fun CardTableSurface(
    table: TableState,
    layout: ComputedTableLayout,
    voice: VoiceUiState,
    onPlayCard: (Card) -> Unit,
    onIllegalCardTap: (String) -> Unit,
    onTapSeat: (Int) -> Unit,
    onToggleVoiceMute: () -> Unit = {},
    onOpenVoicePanel: () -> Unit = {},
    showPlayHelpBulb: Boolean = false,
    onEffectDone: (Long) -> Unit,
    onBubbleExpired: (Long) -> Unit,
    modifier: Modifier = Modifier,
) {
    val viewerPos = table.effectiveViewerPosition
    val seatCount = table.seatCount
    val backColor = CardBackColor.forHandNumber(table.handNo)
    val speakingUsers = remember(voice.peers) {
        voice.peers.filter { it.isSpeaking }.map { it.username.lowercase() }.toSet()
    }

    // Two-tap selection state (resets on deal/turn/trick changes)
    var liftedCardId by remember(table.dealSeq, table.trickNumber, table.myTurnToPlay) {
        mutableStateOf<String?>(null)
    }

    val hasTopRightCap = !table.isPureSpectator && table.mode == GameMode.CLASSIC && table.phase != GamePhase.ENDED
    val fanScale = if (layout.zoom > 1.02f) 0.84f else 0.62f
    val showOpponentFans = !layout.isCompactHeight && (table.phase == GamePhase.BIDDING || table.phase == GamePhase.PLAYING)
    // D3: Keep all bid bubbles visible during BIDDING and after doneBidding until the first card of the hand is played.
    val showBidBubbles = table.phase == GamePhase.BIDDING || (
        table.phase == GamePhase.PLAYING &&
            table.currentTrick.isEmpty() &&
            table.trickHistory.isEmpty() &&
            table.provisionalPlayCard == null
        )

    val displayedHand = table.displayedHandForRender
    val usableHandPaneW = (layout.paneWidth - layout.leftSafeDp - layout.rightSafeDp).coerceAtLeast(200f)
    val handStepDp = if (displayedHand.isNotEmpty()) {
        TableLayoutSolver.computeHandStep(displayedHand.size, layout.handCardWidth, usableHandPaneW)
    } else 0f
    val handTotalW = if (displayedHand.isNotEmpty()) {
        layout.handCardWidth + handStepDp * (displayedHand.size - 1)
    } else 0f
    val handStartX = layout.leftSafeDp + (usableHandPaneW - handTotalW) / 2f
    val handTopY = layout.handCenterY - layout.handCardHeight / 2f

    Box(modifier = modifier.fillMaxSize()) {
        // 1. Felt radial lamp gradient
        Canvas(modifier = Modifier.fillMaxSize().background(BabPalette.FeltEdge)) {
            val center = Offset(size.width * 0.50f, size.height * 0.48f)
            val radius = maxOf(size.width * 0.75f, size.height * 0.70f)
            drawRect(
                brush = Brush.radialGradient(
                    0.0f to BabPalette.FeltLight.copy(alpha = 0.95f),
                    0.46f to BabPalette.FeltBase.copy(alpha = 0.98f),
                    0.78f to BabPalette.FeltDeep,
                    1.0f to BabPalette.FeltEdge,
                    center = center,
                    radius = radius,
                )
            )
        }

        // 2. Opponent seats (LEFT, TOP [classic only], RIGHT, plus BOTTOM in plain spectator table view)
        val showBottomAsSeatPlate = table.isPureSpectator && table.shoulderPosition == null
        val opponentSlots = listOfNotNull(
            RelativeSeat.LEFT,
            if (table.mode == GameMode.CLASSIC) RelativeSeat.TOP else null,
            RelativeSeat.RIGHT,
            if (showBottomAsSeatPlate) RelativeSeat.BOTTOM else null,
        )
        for (slot in opponentSlots) {
            val pos = Positions.positionForRelativeSeat(slot, viewerPos, seatCount) ?: continue
            val seat = table.seats[pos] ?: continue
            val rawPt = layout.seatPositions[slot] ?: continue
            val compactHorizontal = layout.isCompactHeight && (slot == RelativeSeat.TOP || slot == RelativeSeat.BOTTOM)
            val isTurn = table.currentTurn == pos && (table.phase == GamePhase.BIDDING || table.phase == GamePhase.PLAYING)
            val isSpeaking = seat.username.lowercase() in speakingUsers || (seat.ownerUsername?.lowercase() in speakingUsers)
            val watchersHere = table.spectators.count { it.shoulder == pos }
            val ringBoxD = layout.avatarDiameter + 18f
            // r5-table-10: wider plates prevent truncating long player names
            val plateWidth = if (compactHorizontal) 172f else 120f
            val ptX = (rawPt.x - plateWidth / 2f).coerceIn(
                layout.leftSafeDp + 2f,
                (layout.paneWidth - layout.rightSafeDp - plateWidth - 2f).coerceAtLeast(layout.leftSafeDp + 2f),
            )
            val ptY = rawPt.y - ringBoxD / 2f
            // r6-table-6: derive actual on-screen avatar center from clamped ptX so side bid bubbles & fans never drift off the avatar
            val avatarCenterX = if (compactHorizontal) ptX + ringBoxD / 2f else ptX + plateWidth / 2f
            val teamTricksWon = if (table.mode == GameMode.CLASSIC) {
                if (Positions.teamOf(pos) == 1) table.tricks.team1 else table.tricks.team2
            } else {
                seat.tricksWon
            }

            OpponentSeatPlate(
                seat = seat,
                slot = slot,
                mode = table.mode,
                handSize = table.handSize,
                teamTricksWon = teamTricksWon,
                isDealer = table.dealer == pos,
                isTurn = isTurn,
                isSpeaking = isSpeaking,
                isBiddingPhase = table.phase == GamePhase.BIDDING,
                isPlayingPhase = table.phase == GamePhase.PLAYING,
                compactHorizontal = compactHorizontal,
                avatarSizeDp = layout.avatarDiameter,
                watchersCount = watchersHere,
                onClick = { onTapSeat(pos) },
                modifier = Modifier
                    .offset(
                        x = ptX.dp,
                        y = ptY.dp,
                    )
                    .zIndex(50f)
                    .testTag("seat_plate_$pos"),
            )

            // D3 & r6-table-6: Outlined BidBubble anchored to actual avatarCenterX beside TOP/BOTTOM or below LEFT/RIGHT
            if (showBidBubbles && seat.bid != null) {
                val bubbleW = 52f
                val bubbleH = 32f
                val maxBx = (layout.paneWidth - layout.rightSafeDp - bubbleW - 8f).coerceAtLeast(layout.leftSafeDp + 8f)
                val (bx, by) = when (slot) {
                    RelativeSeat.TOP, RelativeSeat.BOTTOM -> {
                        val rightOfAvatar = avatarCenterX + ringBoxD / 2f + 10f
                        rightOfAvatar.coerceAtMost(maxBx - 48f).coerceAtLeast(layout.leftSafeDp + 8f) to (rawPt.y - bubbleH / 2f)
                    }
                    RelativeSeat.LEFT -> {
                        (avatarCenterX - bubbleW / 2f).coerceIn(layout.leftSafeDp + 8f, maxBx) to (rawPt.y + ringBoxD / 2f + 24f)
                    }
                    RelativeSeat.RIGHT -> {
                        (avatarCenterX - bubbleW / 2f).coerceIn(layout.leftSafeDp + 8f, maxBx) to (rawPt.y + ringBoxD / 2f + 24f)
                    }
                }
                BidBubbleBadge(
                    bid = seat.bid,
                    modifier = Modifier
                        .offset(x = bx.dp, y = by.dp)
                        .zIndex(55f),
                )
            }

            // D2 & r6-table-6: Small fanned stack of card backs aligned with avatarCenterX
            if (showOpponentFans && seat.cardsInHand > 0) {
                val fanW = 96f * fanScale
                val fanH = 46f * fanScale
                val maxFx = (layout.paneWidth - layout.rightSafeDp - fanW - 8f).coerceAtLeast(layout.leftSafeDp + 8f)
                val (fx, fy) = when (slot) {
                    RelativeSeat.TOP -> {
                        (avatarCenterX - fanW / 2f) to (rawPt.y + ringBoxD / 2f + 22f)
                    }
                    RelativeSeat.LEFT -> {
                        (avatarCenterX - fanW / 2f).coerceIn(layout.leftSafeDp + 8f, maxFx) to (rawPt.y - ringBoxD / 2f - fanH - 4f)
                    }
                    RelativeSeat.RIGHT -> {
                        if (hasTopRightCap && layout.isCompactWidth) {
                            (avatarCenterX - ringBoxD / 2f - fanW - 8f).coerceAtLeast(layout.leftSafeDp + 8f) to (rawPt.y - fanH / 2f)
                        } else {
                            (avatarCenterX - fanW / 2f).coerceIn(layout.leftSafeDp + 8f, maxFx) to (rawPt.y - ringBoxD / 2f - fanH - 4f)
                        }
                    }
                    RelativeSeat.BOTTOM -> {
                        (avatarCenterX - fanW / 2f) to (rawPt.y - ringBoxD / 2f - fanH - 6f)
                    }
                }
                OpponentCardFan(
                    count = seat.cardsInHand,
                    backColor = backColor,
                    scale = fanScale,
                    modifier = Modifier
                        .offset(x = fx.dp, y = fy.dp)
                        .zIndex(45f),
                )
            }
        }

        // 3. D5 & M9 & r5-table-7: Trick History unlabelled outlined tracks (respects leftSafeDp & clears left seat)
        val showTrickPiles = table.phase == GamePhase.PLAYING && (
            table.teamBids != null ||
                table.trickHistory.isNotEmpty() ||
                (table.mode == GameMode.GYB && table.seats.values.any { it.bid != null })
            )
        if (showTrickPiles) {
            val bottomSeatPosForDealer = table.myPosition ?: table.shoulderPosition
            val iAmDealer = bottomSeatPosForDealer != null && table.dealer == bottomSeatPosForDealer && !showBottomAsSeatPlate
            val pileHeight = if (table.mode == GameMode.GYB) 46f else 44f
            val leftSeatBottom = (layout.seatPositions[RelativeSeat.LEFT]?.y ?: 0f) + (layout.avatarDiameter + 18f) / 2f + 22f
            val pileY = when {
                showBottomAsSeatPlate && layout.isCompactHeight -> {
                    // Landscape plain spectator (r5-table-7): sit below left seat nameplate, near bottom-left
                    maxOf(leftSeatBottom + 4f, layout.paneHeight - layout.bottomSafeDp - pileHeight - 10f)
                        .coerceAtMost(layout.paneHeight - layout.bottomSafeDp - pileHeight - 4f)
                }
                showBottomAsSeatPlate -> {
                    (layout.spectatorBottomPlateTopDp - pileHeight - 14f)
                        .coerceAtLeast(leftSeatBottom + 8f)
                }
                layout.isCompactHeight -> {
                    (handTopY - pileHeight - (if (iAmDealer) 22f else 6f))
                        .coerceAtLeast(layout.topSafeDp + 72f)
                }
                else -> {
                    (handTopY - pileHeight - (if (iAmDealer) 28f else 12f))
                        .coerceAtLeast(layout.topSafeDp + 100f)
                }
            }
            TrickHistoryPiles(
                table = table,
                modifier = Modifier
                    .offset(
                        x = (layout.leftSafeDp + 10f).dp,
                        y = pileY.dp,
                    )
                    .zIndex(25f),
            )
        }

        // 4. Current trick cards in center cluster (including local provisional play until server confirms)
        val provisionalCard = table.provisionalPlayCard
        val trickCardsToRender = buildList {
            for (played in table.currentTrick) add(played to false)
            if (provisionalCard != null && table.myPosition != null) {
                add(com.babonline.android.rules.PlayedCardEntry(table.myPosition, provisionalCard) to true)
            }
        }
        for ((idx, pair) in trickCardsToRender.withIndex()) {
            val (played, isProvisional) = pair
            key("trick_${table.trickNumber}_${played.position}_${played.card.id}") {
                val slot = Positions.relativeSeat(played.position, viewerPos, seatCount)
                val targetPt = layout.trickSlots[slot] ?: layout.trickClusterCenter
                val originPt = layout.seatPositions[slot] ?: layout.trickClusterCenter

                var arrived by remember { mutableStateOf(false) }
                LaunchedEffect(Unit) { arrived = true }

                val animX = animateFloatAsState(
                    targetValue = if (arrived) targetPt.x else originPt.x,
                    animationSpec = tween(250, easing = FastOutSlowInEasing),
                    label = "trickX_${played.position}",
                )
                val animY = animateFloatAsState(
                    targetValue = if (arrived) targetPt.y else originPt.y,
                    animationSpec = tween(250, easing = FastOutSlowInEasing),
                    label = "trickY_${played.position}",
                )
                val playerOwner = table.ownerName(played.position)
                val desc = if (isProvisional) {
                    "${played.card.spokenName}, sending your play"
                } else {
                    "${played.card.spokenName}, played by $playerOwner"
                }

                PlayingCardView(
                    card = played.card,
                    cornerRadius = 6.dp,
                    elevation = 6.dp,
                    contentDescriptionOverride = desc,
                    modifier = Modifier
                        .offset {
                            IntOffset(
                                ((animX.value - layout.trickCardWidth / 2f) * density).roundToInt(),
                                ((animY.value - layout.trickCardHeight / 2f) * density).roundToInt(),
                            )
                        }
                        .size(width = layout.trickCardWidth.dp, height = layout.trickCardHeight.dp)
                        .graphicsLayer { alpha = if (isProvisional) 0.86f else 1f }
                        .zIndex(30f + idx),
                )
            }
        }

        // 5. D4, M8, M9, D3: My own seat row just above my hand (fixed position clearing bulb & rightSafeDp, plus my own BidBubble)
        val bottomSeatPos = table.myPosition ?: table.shoulderPosition
        val hideMyRowForBidOverlay = table.showMyBidSheet ||
            (table.isPureSpectator && table.shoulderPosition != null && table.phase == GamePhase.BIDDING && table.currentTurn == table.shoulderPosition)
        if (bottomSeatPos != null && !hideMyRowForBidOverlay && (table.phase == GamePhase.BIDDING || table.phase == GamePhase.PLAYING)) {
            val bottomSeat = table.seats[bottomSeatPos]
            if (bottomSeat != null) {
                // Small gold "D" dealer badge at left end of my hand (respects leftSafeDp, M9)
                if (table.dealer == bottomSeatPos && displayedHand.isNotEmpty()) {
                    DealerChip(
                        modifier = Modifier
                            .offset(
                                x = handStartX.coerceAtLeast(layout.leftSafeDp + 10f).dp,
                                y = (handTopY - 22f).coerceAtLeast(layout.topSafeDp + 8f).dp,
                            )
                            .zIndex(62f),
                    )
                }

                // D3 & r6-table-5: Show my own BidBubble strictly ABOVE MySeatRow (so it never overlaps my HSI tag at 411dp)
                if (showBidBubbles && bottomSeat.bid != null) {
                    BidBubbleBadge(
                        bid = bottomSeat.bid,
                        modifier = Modifier
                            .offset(
                                x = (layout.trickClusterCenter.x - 26f).dp,
                                y = (layout.stripTopDp - 36f).coerceAtLeast(layout.topSafeDp + 12f).dp,
                            )
                            .zIndex(61f),
                    )
                }

                val isSendingPlay = !table.isPureSpectator && table.pending?.action == "play"
                val showMicInRow = voice.isActive && !table.isPureSpectator
                // M8: Always reserve the /help bulb slot in Classic portrait/split-screen so mic NEVER jumps when turn starts!
                // M9: Include layout.rightSafeDp so mic is never buried under 3-button navigation bar in landscape!
                val reserveBulbSlot = !table.isPureSpectator &&
                    table.mode == GameMode.CLASSIC &&
                    !(layout.isCompactHeight && !layout.isCompactWidth)
                val rightEndPad = layout.rightSafeDp + (if (reserveBulbSlot) 64f else 14f)
                val myTeamTricksWon = if (table.mode == GameMode.CLASSIC) {
                    if (Positions.teamOf(bottomSeatPos) == 1) table.tricks.team1 else table.tricks.team2
                } else {
                    bottomSeat.tricksWon
                }
                MySeatRow(
                    seat = bottomSeat,
                    mode = table.mode,
                    handSize = table.handSize,
                    teamTricksWon = myTeamTricksWon,
                    isPlayingPhase = table.phase == GamePhase.PLAYING,
                    isSendingPlay = isSendingPlay,
                    isTurn = (table.myTurnToBid || table.myTurnToPlay) ||
                        (table.isPureSpectator && table.currentTurn == bottomSeatPos),
                    overrideHsi = if (table.isPureSpectator) table.shoulderHsi else null,
                    voice = if (showMicInRow) voice else null,
                    compactRow = layout.isCompactHeight,
                    onToggleVoiceMute = onToggleVoiceMute,
                    onOpenVoicePanel = onOpenVoicePanel,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .offset(x = (-rightEndPad).dp, y = layout.stripTopDp.dp)
                        .zIndex(60f),
                )
            }
        }

        // 6. D8: Straight, flat horizontal hand row, evenly overlapped (no arc, no card rotation)
        if (displayedHand.isNotEmpty() && (table.phase == GamePhase.BIDDING || table.phase == GamePhase.PLAYING)) {
            val leadCard = table.currentTrick.firstOrNull()?.card
            val leadPos = table.leadPosition ?: table.currentTrick.firstOrNull()?.position
            val canTapToPlay = table.myTurnToPlay && !table.isPureSpectator
            val suggestedCard = table.activeHint?.suggestedCard

            for ((index, card) in displayedHand.withIndex()) {
                key(card.id) {
                    val legality = if (canTapToPlay && table.myPosition != null) {
                        CardLegality.canPlayCard(
                            card = card,
                            hand = displayedHand,
                            leadCard = leadCard,
                            trump = table.trump,
                            trumpBroken = table.trumpBroken,
                            isLeading = table.currentTrick.isEmpty(),
                            leadPosition = leadPos,
                            playerPosition = table.myPosition,
                            seatCount = seatCount,
                        )
                    } else {
                        com.babonline.android.rules.LegalityResult(true)
                    }

                    val isLifted = liftedCardId == card.id && canTapToPlay && legality.legal
                    val liftOffset = animateFloatAsState(
                        targetValue = if (isLifted) -layout.cardLiftDp else 0f,
                        animationSpec = tween(150, easing = FastOutSlowInEasing),
                        label = "lift_${card.id}",
                    )

                    val xDp = handStartX + handStepDp * index
                    val baseYDp = handTopY
                    val isSuggested = suggestedCard == card
                    val spokenDesc = buildString {
                        append(card.spokenName)
                        if (isSuggested) append(", suggested")
                    }
                    val spokenState = when {
                        table.pending?.action == "play" -> "Your card is on its way"
                        table.isPureSpectator -> null
                        table.phase == GamePhase.BIDDING -> "Bid first"
                        table.stage == SnapshotStage.TRICK_RESOLVING -> "Waiting for next trick"
                        !canTapToPlay -> "Wait for your turn"
                        !legality.legal -> "Cannot be played: ${legality.reason ?: "illegal play"}"
                        isLifted -> "Selected, tap again to play"
                        else -> "Playable"
                    }

                    // M7: Match iOS & web — dim my hand during PLAYING when not my turn AND during BIDDING while others bid
                    val dimCard = when {
                        table.isPureSpectator -> false
                        table.phase == GamePhase.BIDDING && !table.myTurnToBid -> true
                        table.phase == GamePhase.PLAYING && !canTapToPlay -> true
                        canTapToPlay && !legality.legal -> true
                        else -> false
                    }
                    PlayingCardView(
                        card = card,
                        dimmed = dimCard,
                        suggested = isSuggested,
                        cornerRadius = 7.dp,
                        elevation = if (isLifted) 12.dp else 4.dp,
                        contentDescriptionOverride = null,
                        modifier = Modifier
                            .offset {
                                IntOffset(
                                    (xDp * density).roundToInt(),
                                    ((baseYDp + liftOffset.value) * density).roundToInt(),
                                )
                            }
                            .size(width = layout.handCardWidth.dp, height = layout.handCardHeight.dp)
                            .zIndex(if (isLifted) 140f else 100f + index)
                            .semantics {
                                contentDescription = spokenDesc
                                if (spokenState != null) stateDescription = spokenState
                                if (canTapToPlay) role = Role.Button
                            }
                            .clickable(enabled = canTapToPlay) {
                                if (!legality.legal) {
                                    onIllegalCardTap(legality.reason ?: "Illegal play")
                                } else if (liftedCardId == card.id) {
                                    liftedCardId = null
                                    onPlayCard(card)
                                } else {
                                    liftedCardId = card.id
                                }
                            },
                    )
                }
            }
        }

        // 7. Special Effects (Bore, Over-Trump, Rainbow, Trick Sweep)
        for (effect in table.effects) {
            key(effect.id) {
                TableEffectOverlay(
                    effect = effect,
                    layout = layout,
                    viewerPos = viewerPos,
                    seatCount = seatCount,
                    onFinished = { onEffectDone(effect.id) },
                )
            }
        }

        // 8. Ephemeral Chat Bubbles over the felt
        for (bubble in table.chatBubbles) {
            key(bubble.id) {
                LaunchedEffect(bubble.id) {
                    delay(4_500L)
                    onBubbleExpired(bubble.id)
                }
                val anchor = if (bubble.isSpectator || bubble.position == null) {
                    TablePoint(layout.paneWidth / 2f, layout.handCenterY - layout.handCardHeight / 2f - 68f)
                } else {
                    val slot = Positions.relativeSeat(bubble.position, viewerPos, seatCount)
                    layout.seatPositions[slot] ?: layout.trickClusterCenter
                }
                val maxBubbleX = (layout.paneWidth - layout.rightSafeDp - 188f).coerceAtLeast(layout.leftSafeDp + 8f)
                val maxBubbleY = (layout.paneHeight - layout.bottomSafeDp - 100f).coerceAtLeast(layout.topSafeDp + 12f)
                Surface(
                    color = if (bubble.isSpectator) BabPalette.FeltLight.copy(alpha = 0.95f) else BabPalette.TextPrimary.copy(alpha = 0.93f),
                    shape = RoundedCornerShape(14.dp),
                    shadowElevation = 6.dp,
                    modifier = Modifier
                        .offset(
                            x = (anchor.x - 90f).coerceIn(layout.leftSafeDp + 8f, maxBubbleX).dp,
                            y = (anchor.y - 46f).coerceIn(layout.topSafeDp + 12f, maxBubbleY).dp,
                        )
                        .widthIn(max = 180.dp)
                        .zIndex(290f),
                ) {
                    Text(
                        text = if (bubble.isSpectator) "${bubble.username}: ${bubble.message}" else bubble.message,
                        color = if (bubble.isSpectator) BabPalette.TextPrimary else BabPalette.TextOnLight,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium,
                        style = LocalTextStyle.current.copy(textDirection = TextDirection.Content),
                        maxLines = 3,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                    )
                }
            }
        }
    }
}

internal data class SeatPipsSpec(
    val slots: Int,
    val need: Int,
    val won: Int,
    val isBore: Boolean,
) {
    companion object {
        fun from(seat: SeatInfo, handSize: Int, teamTricksWon: Int = seat.tricksWon): SeatPipsSpec? {
            val bid = seat.bid ?: return null
            val isBore = BidRules.isBore(bid)
            val need = if (isBore) handSize.coerceIn(1, 13) else (bid.toIntOrNull() ?: 0).coerceIn(0, 13)
            // D1 (r5-table-2): on a bore, iOS & web count the TEAM's won tricks, not just the individual seat's!
            val won = (if (isBore) teamTricksWon else seat.tricksWon).coerceAtLeast(0)
            val slots = maxOf(need, won).coerceAtMost(13)
            if (slots <= 0) return null
            return SeatPipsSpec(slots = slots, need = need, won = won, isBore = isBore)
        }
    }
}

@Composable
private fun DealerChip(modifier: Modifier = Modifier) {
    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier
            .size(18.dp)
            .clip(CircleShape)
            .background(BabPalette.Gold)
            .border(1.dp, BabPalette.Surface0, CircleShape)
            .semantics { contentDescription = "Dealer" },
    ) {
        Text(
            text = "D",
            color = BabPalette.TextOnPrimary,
            fontSize = 11.sp,
            fontWeight = FontWeight.ExtraBold,
        )
    }
}

/**
 * D1: Horseshoe ring of trick pips around an opponent avatar (open at the bottom over the name).
 * Matches iOS TableLayout+Pips.swift / SeatPipsNode.swift.
 */
@Composable
private fun SeatPipsRing(
    spec: SeatPipsSpec,
    teamColor: Color,
    avatarSizeDp: Float,
    modifier: Modifier = Modifier,
) {
    val boxD = avatarSizeDp + 18f
    Canvas(
        modifier = modifier
            .size(boxD.dp)
            .clearAndSetSemantics {},
    ) {
        val center = Offset(size.width / 2f, size.height / 2f)
        val pipRadius = (avatarSizeDp / 2f + 5f).dp.toPx()
        val boreRadius = pipRadius + 3.5.dp.toPx()
        val dotRadius = 2.5.dp.toPx()
        val halfSpanRad = 128.0 * PI / 180.0

        if (spec.isBore) {
            val halfSpanDeg = 128f
            drawArc(
                color = BabPalette.DangerSolid,
                startAngle = -90f - halfSpanDeg,
                sweepAngle = halfSpanDeg * 2f,
                useCenter = false,
                topLeft = Offset(center.x - boreRadius, center.y - boreRadius),
                size = Size(boreRadius * 2f, boreRadius * 2f),
                style = Stroke(width = 1.5.dp.toPx(), cap = StrokeCap.Round),
            )
        }

        val n = spec.slots
        val step = if (n > 1) min(PI / 4.0, (2.0 * halfSpanRad) / (n - 1)) else 0.0
        for (i in 0 until n) {
            val angle = (i - (n - 1) / 2.0) * step
            val cx = center.x + (pipRadius * sin(angle)).toFloat()
            val cy = center.y - (pipRadius * cos(angle)).toFloat()
            val c = Offset(cx, cy)
            when {
                i < spec.won && i < spec.need -> {
                    drawCircle(color = teamColor, radius = dotRadius, center = c)
                }
                i < spec.won -> {
                    drawCircle(color = BabPalette.Gold, radius = dotRadius, center = c)
                }
                else -> {
                    drawCircle(color = BabPalette.Surface0.copy(alpha = 0.72f), radius = dotRadius, center = c)
                    drawCircle(
                        color = BabPalette.TextSecondary.copy(alpha = 0.78f),
                        radius = dotRadius - 0.5.dp.toPx(),
                        center = c,
                        style = Stroke(width = 1.dp.toPx()),
                    )
                }
            }
        }
    }
}

/**
 * D2: Compact curved fan of card backs for an opponent seat, shrinking as cards are played.
 * Matches iOS TableLayout+Fans.swift math (`fanStep = 5`, `fanTurn = 0.04 rad`, `fanDrop = 0.0012`).
 */
@Composable
private fun OpponentCardFan(
    count: Int,
    backColor: CardBackColor,
    scale: Float,
    modifier: Modifier = Modifier,
) {
    val n = count.coerceIn(0, 13)
    if (n <= 0) return
    val boxW = 96f * scale
    val boxH = 46f * scale
    val cardW = 26f * scale
    val cardH = 37.7f * scale
    val step = 5f * scale

    Box(
        modifier = modifier
            .size(width = boxW.dp, height = boxH.dp)
            .clearAndSetSemantics {},
    ) {
        for (i in 0 until n) {
            val t = i - (n - 1) / 2f
            val rawX = t * 5f
            val dx = t * step
            val dy = 0.0012f * rawX * rawX * scale
            val rotDeg = t * 2.3f
            val leftDp = boxW / 2f + dx - cardW / 2f
            val topDp = boxH / 2f + dy - cardH / 2f
            CardBackView(
                color = backColor,
                cornerRadius = 2.dp,
                elevation = 1.dp,
                smallHint = true,
                decorative = true,
                modifier = Modifier
                    .offset(x = leftDp.dp, y = topDp.dp)
                    .size(width = cardW.dp, height = cardH.dp)
                    .rotate(rotDeg),
            )
        }
    }
}

/**
 * D3: Outlined rounded bid bubble shown beside/below seats during BIDDING (matches iOS BidBubbleNode).
 */
@Composable
private fun BidBubbleBadge(
    bid: String,
    modifier: Modifier = Modifier,
) {
    val isBore = BidRules.isBore(bid)
    Surface(
        color = BabPalette.Surface0.copy(alpha = 0.84f),
        shape = RoundedCornerShape(8.dp),
        border = BorderStroke(1.5.dp, if (isBore) BabPalette.Primary else BabPalette.Primary),
        shadowElevation = 2.dp,
        modifier = modifier
            .size(width = 52.dp, height = 32.dp)
            .semantics { contentDescription = "Bid $bid" },
    ) {
        Box(contentAlignment = Alignment.Center) {
            Text(
                text = bid,
                color = BabPalette.TextPrimary,
                fontSize = 17.sp,
                fontWeight = FontWeight.Bold,
                maxLines = 1,
            )
        }
    }
}

@Composable
private fun TurnGlowRing(avatarSizeDp: Float) {
    val infinite = rememberInfiniteTransition(label = "turnPulse")
    val glowAlpha = infinite.animateFloat(
        initialValue = 0.22f,
        targetValue = 0.55f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 800, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "turnGlowAlpha",
    )
    Box(
        modifier = Modifier
            .size((avatarSizeDp + 16f).dp)
            .graphicsLayer { alpha = glowAlpha.value }
            .clip(CircleShape)
            .background(BabPalette.Gold),
    )
}

@Composable
private fun OpponentSeatPlate(
    seat: SeatInfo,
    slot: RelativeSeat,
    mode: GameMode,
    handSize: Int,
    teamTricksWon: Int = seat.tricksWon,
    isDealer: Boolean,
    isTurn: Boolean,
    isSpeaking: Boolean,
    isBiddingPhase: Boolean,
    isPlayingPhase: Boolean,
    compactHorizontal: Boolean = false,
    avatarSizeDp: Float,
    watchersCount: Int,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val accent = seatAccentColor(seat.position, mode)
    val pipsSpec = if (isPlayingPhase) SeatPipsSpec.from(seat, handSize, teamTricksWon) else null
    val ringBoxD = avatarSizeDp + 18f

    // Preserve TalkBack spoken text ("2 of 3 tricks, 11 cards"; on bore count team tricks)
    val seatSpoken = buildString {
        append(seat.ownerName)
        if (isDealer) append(", dealer")
        if (isTurn) append(", current turn")
        seat.bid?.let { b ->
            if (isBiddingPhase) {
                append(", bid $b")
            } else {
                val effectiveWon = if (BidRules.isBore(b) && mode == GameMode.CLASSIC) teamTricksWon else seat.tricksWon
                append(", $effectiveWon of $b tricks")
            }
        }
        if (seat.cardsInHand > 0) append(", ${seat.cardsInHand} cards")
        if (seat.isDisconnected) append(", disconnected")
    }

    val avatarWithRing: @Composable () -> Unit = {
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier.size(ringBoxD.dp),
        ) {
            if (isTurn) TurnGlowRing(avatarSizeDp = avatarSizeDp)
            if (isSpeaking) {
                Box(
                    modifier = Modifier
                        .size((avatarSizeDp + 8f).dp)
                        .clip(CircleShape)
                        .border(2.dp, BabPalette.Success, CircleShape),
                )
            }
            if (pipsSpec != null) {
                SeatPipsRing(
                    spec = pipsSpec,
                    teamColor = accent,
                    avatarSizeDp = avatarSizeDp,
                )
            }
            BabAvatar(
                username = seat.username,
                stockPic = seat.stockPic,
                avatarUrl = seat.avatarUrl,
                isBot = seat.isBot,
                size = avatarSizeDp.dp,
                ringColor = accent.copy(alpha = 0.72f),
                ringWidth = 1.5.dp,
            )
            // Small gold "D" dealer chip placed cleanly outside the horseshoe ring and inside screen bounds
            if (isDealer) {
                val dealerSideStart = slot != RelativeSeat.RIGHT
                DealerChip(
                    modifier = Modifier
                        .align(if (dealerSideStart) Alignment.CenterStart else Alignment.CenterEnd)
                        .offset(x = if (dealerSideStart) (-18).dp else 18.dp),
                )
            }
            if (seat.askedHelp || seat.tutorial) {
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .align(Alignment.BottomStart)
                        .offset(x = (-2).dp, y = 2.dp)
                        .size(16.dp)
                        .clip(CircleShape)
                        .background(BabPalette.Surface0.copy(alpha = 0.92f))
                        .border(1.dp, BabPalette.LineStrong, CircleShape),
                ) {
                    Icon(
                        imageVector = if (seat.askedHelp) Icons.Default.Lightbulb else Icons.Default.School,
                        contentDescription = if (seat.askedHelp) "Asked for help" else "Tutorial active",
                        tint = if (seat.askedHelp) BabPalette.Gold else BabPalette.Primary,
                        modifier = Modifier.size(10.dp),
                    )
                }
            }
            if (watchersCount > 0) {
                Surface(
                    color = BabPalette.Surface0.copy(alpha = 0.9f),
                    shape = RoundedCornerShape(BabRadius.pill),
                    border = BorderStroke(1.dp, BabPalette.TeamA.copy(alpha = 0.7f)),
                    modifier = Modifier
                        .align(Alignment.TopStart)
                        .offset(x = (-4).dp, y = (-2).dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(2.dp),
                        modifier = Modifier.padding(horizontal = 4.dp, vertical = 1.dp),
                    ) {
                        Icon(Icons.Default.Visibility, null, tint = BabPalette.TeamA, modifier = Modifier.size(9.dp))
                        if (watchersCount > 1) {
                            Text("$watchersCount", color = BabPalette.TextPrimary, fontSize = 8.sp, fontWeight = FontWeight.Bold)
                        }
                    }
                }
            }
        }
    }

    if (compactHorizontal) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            modifier = modifier
                .width(172.dp)
                .semantics(mergeDescendants = true) {
                    contentDescription = seatSpoken
                    role = Role.Button
                }
                .clickable(onClick = onClick),
        ) {
            avatarWithRing()
            Text(
                text = seat.username,
                color = if (seat.isDisconnected) BabPalette.Warning else BabPalette.TextPrimary,
                fontSize = 11.sp,
                fontWeight = FontWeight.Bold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
        }
        return
    }

    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = modifier
            .width(120.dp)
            .semantics(mergeDescendants = true) {
                contentDescription = seatSpoken
                role = Role.Button
            }
            .clickable(onClick = onClick),
    ) {
        avatarWithRing()
        Text(
            text = seat.username,
            color = if (seat.isDisconnected) BabPalette.Warning else BabPalette.TextPrimary,
            fontSize = 11.sp,
            fontWeight = FontWeight.Bold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(horizontal = 2.dp),
        )
    }
}

/**
 * D4: My own seat's compact row just above my hand:
 * my trick pips in a small dark pill, HSI tag below/beside it, and the voice mic button.
 * Matches iOS TableLayout+SeatRow.swift / ios-trick-mid-lead3.png.
 */
@Composable
private fun MySeatRow(
    seat: SeatInfo,
    mode: GameMode,
    handSize: Int,
    teamTricksWon: Int = seat.tricksWon,
    isPlayingPhase: Boolean,
    isSendingPlay: Boolean,
    isTurn: Boolean,
    overrideHsi: Double?,
    voice: VoiceUiState?,
    compactRow: Boolean,
    onToggleVoiceMute: () -> Unit,
    onOpenVoicePanel: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val accent = seatAccentColor(seat.position, mode)
    val displayHsi = overrideHsi ?: seat.hsi
    val pipsSpec = if (isPlayingPhase) SeatPipsSpec.from(seat, handSize, teamTricksWon) else null
    val hsiLabel = displayHsi?.let { "HSI ${String.format(Locale.US, "%.1f", it)}" }

    val spokenSummary = buildString {
        if (isSendingPlay) append("Your card is on its way. ")
        else if (isTurn) append("Your turn. ")
        seat.bid?.let { b ->
            if (isPlayingPhase) {
                val isBore = BidRules.isBore(b)
                val spokenWon = if (isBore) teamTricksWon else seat.tricksWon
                val spokenTarget = if (isBore) "$handSize bore" else b
                append("$spokenWon of $spokenTarget tricks")
            } else {
                append("Bid $b")
            }
        }
        if (hsiLabel != null) {
            if (isNotEmpty()) append(", ")
            append(hsiLabel)
        }
    }

    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        modifier = modifier.semantics {
            if (spokenSummary.isNotEmpty()) contentDescription = spokenSummary
            if (isSendingPlay) liveRegion = LiveRegionMode.Polite
        },
    ) {
        if (compactRow) {
            // Single compact horizontal row in short landscape panes
            if (pipsSpec != null) {
                MySeatPipsPill(spec = pipsSpec, teamColor = accent)
            }
            if (hsiLabel != null) {
                HsiTagBadge(text = hsiLabel)
            }
        } else {
            // iOS `.compact` form: pips pill neatly above HSI tag
            Column(
                horizontalAlignment = Alignment.Start,
                verticalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                if (pipsSpec != null) {
                    MySeatPipsPill(spec = pipsSpec, teamColor = accent)
                }
                if (hsiLabel != null) {
                    HsiTagBadge(text = hsiLabel)
                }
            }
        }

        if (voice != null && voice.isActive) {
            VoiceMuteButton(
                voice = voice,
                onToggleMute = onToggleVoiceMute,
                onLongPressOpenPanel = onOpenVoicePanel,
            )
        }
    }
}

@Composable
private fun MySeatPipsPill(
    spec: SeatPipsSpec,
    teamColor: Color,
) {
    val rows = if (spec.slots <= 7) listOf(spec.slots) else listOf((spec.slots + 1) / 2, spec.slots / 2)
    val cols = rows.maxOrNull() ?: 1
    val dotDp = 5f
    val gapDp = 2f
    val stepDp = dotDp + gapDp
    val pillW = (cols - 1) * stepDp + dotDp + 8f
    val pillH = (rows.size - 1) * stepDp + dotDp + 6f

    Surface(
        color = BabPalette.Surface0.copy(alpha = 0.84f),
        shape = RoundedCornerShape(BabRadius.pill),
        border = if (spec.isBore) BorderStroke(1.dp, BabPalette.DangerSolid) else null,
        modifier = Modifier
            .size(width = pillW.dp, height = pillH.dp)
            .clearAndSetSemantics {},
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            val dotR = (dotDp / 2f).dp.toPx()
            val stepPx = stepDp.dp.toPx()
            var idx = 0
            val rowCount = rows.size
            for ((rIdx, countInRow) in rows.withIndex()) {
                val cy = if (rowCount == 1) {
                    size.height / 2f
                } else {
                    size.height / 2f + (rIdx - 0.5f) * stepPx
                }
                val rowW = (countInRow - 1) * stepPx
                val startX = size.width / 2f - rowW / 2f
                for (cIdx in 0 until countInRow) {
                    val c = Offset(startX + cIdx * stepPx, cy)
                    when {
                        idx < spec.won && idx < spec.need -> {
                            drawCircle(color = teamColor, radius = dotR, center = c)
                        }
                        idx < spec.won -> {
                            drawCircle(color = BabPalette.Gold, radius = dotR, center = c)
                        }
                        else -> {
                            drawCircle(color = BabPalette.Surface0.copy(alpha = 0.72f), radius = dotR, center = c)
                            drawCircle(
                                color = BabPalette.TextSecondary.copy(alpha = 0.78f),
                                radius = dotR - 0.5.dp.toPx(),
                                center = c,
                                style = Stroke(width = 1.dp.toPx()),
                            )
                        }
                    }
                    idx++
                }
            }
        }
    }
}

@Composable
private fun HsiTagBadge(text: String) {
    Surface(
        color = BabPalette.Surface0.copy(alpha = 0.84f),
        shape = RoundedCornerShape(6.dp),
        border = BorderStroke(1.dp, BabPalette.LineStrong.copy(alpha = 0.8f)),
    ) {
        Text(
            text = text,
            color = BabPalette.Gold,
            fontSize = 11.sp,
            fontWeight = FontWeight.SemiBold,
            fontFamily = FontFamily.Monospace,
            maxLines = 1,
            modifier = Modifier.padding(horizontal = 7.dp, vertical = 2.dp),
        )
    }
}

/**
 * D5: Unlabelled outlined trick-history tracks at bottom-left (matches iOS TrickHistoryNode).
 * Classic: opponents' row on top, my team's row below (nearer my hand).
 * GYB: 3 squatter rows stacked bottom-to-top (mine, next in turn, third).
 */
@Composable
private fun TrickHistoryPiles(
    table: TableState,
    modifier: Modifier = Modifier,
) {
    if (table.mode == GameMode.GYB) {
        val viewerPos = table.shoulderPosition ?: table.myPosition ?: 1
        val nextPos = (viewerPos % 3) + 1
        val thirdPos = ((viewerPos + 1) % 3) + 1
        // Bottom to top: mine, next, third (rendered top-to-bottom in Column: third, next, mine)
        val rows = listOf(thirdPos, nextPos, viewerPos)
        Column(
            verticalArrangement = Arrangement.spacedBy(3.dp),
            modifier = modifier.clearAndSetSemantics {},
        ) {
            rows.forEach { pos ->
                val seat = table.seats[pos]
                val won = seat?.tricksWon ?: 0
                val bid = if (BidRules.isBore(seat?.bid)) table.handSize else (seat?.bid?.toIntOrNull() ?: 0)
                TrickTrackRow(
                    won = won,
                    bidTotal = bid,
                    fillColor = seatAccentColor(pos, GameMode.GYB),
                    slotWidthDp = 8f,
                    slotHeightDp = 9f,
                )
            }
        }
    } else {
        val anchorPos = table.shoulderPosition ?: table.myPosition ?: 1
        val myTeam = Positions.teamOf(anchorPos)
        val oppTeam = if (myTeam == 1) 2 else 1
        val myWon = if (myTeam == 1) table.tricks.team1 else table.tricks.team2
        val oppWon = if (oppTeam == 1) table.tricks.team1 else table.tricks.team2
        val myBid = if (myTeam == 1) table.teamBids?.team1 ?: 0 else table.teamBids?.team2 ?: 0
        val oppBid = if (oppTeam == 1) table.teamBids?.team1 ?: 0 else table.teamBids?.team2 ?: 0
        val myColor = if (myTeam == 1) BabPalette.TeamA else BabPalette.TeamB
        val oppColor = if (oppTeam == 1) BabPalette.TeamA else BabPalette.TeamB

        // Opponents' row on top, my team's row below (nearer my hand)
        Column(
            verticalArrangement = Arrangement.spacedBy(6.dp),
            modifier = modifier.clearAndSetSemantics {},
        ) {
            TrickTrackRow(won = oppWon, bidTotal = oppBid, fillColor = oppColor, slotWidthDp = 9f, slotHeightDp = 13f)
            TrickTrackRow(won = myWon, bidTotal = myBid, fillColor = myColor, slotWidthDp = 9f, slotHeightDp = 13f)
        }
    }
}

@Composable
private fun TrickTrackRow(
    won: Int,
    bidTotal: Int,
    fillColor: Color,
    slotWidthDp: Float,
    slotHeightDp: Float,
) {
    val slots = maxOf(1, bidTotal, won).coerceAtMost(13)
    val safe = won >= bidTotal
    val borderColor = if (safe) BabPalette.Success.copy(alpha = 0.85f) else BabPalette.DangerSolid.copy(alpha = 0.82f)

    Box(
        modifier = Modifier
            .border(1.dp, borderColor, RoundedCornerShape(4.dp))
            .background(BabPalette.Surface0.copy(alpha = 0.28f), RoundedCornerShape(4.dp))
            .padding(2.dp),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
            for (i in 0 until slots) {
                val filled = i < won
                Box(
                    modifier = Modifier
                        .size(width = slotWidthDp.dp, height = slotHeightDp.dp)
                        .clip(RoundedCornerShape(1.5.dp))
                        .background(
                            if (filled) fillColor else BabPalette.Surface3.copy(alpha = 0.25f)
                        ),
                )
            }
        }
    }
}

@Composable
private fun TableEffectOverlay(
    effect: TableVisualEffect,
    layout: ComputedTableLayout,
    viewerPos: Int,
    seatCount: Int,
    onFinished: () -> Unit,
) {
    when (effect) {
        is TableVisualEffect.Bore -> {
            val asset = when (effect.level) {
                "2B" -> "images/2b.png"
                "3B" -> "images/3b.png"
                "4B" -> "images/4b.png"
                else -> "images/b.png"
            }
            AnimatedSpritePopup(
                assetPath = asset,
                desc = "${effect.level} Bore",
                center = layout.trickClusterCenter,
                sizeDp = 110f,
                holdMs = 1500L,
                onFinished = onFinished,
            )
        }
        is TableVisualEffect.OverTrump -> {
            AnimatedSpritePopup(
                assetPath = "images/ot.png",
                desc = "Over Trump",
                center = TablePoint(layout.trickClusterCenter.x - 42f, layout.trickClusterCenter.y - 46f),
                sizeDp = 96f,
                holdMs = 1500L,
                onFinished = onFinished,
            )
        }
        is TableVisualEffect.Rainbow -> {
            val slot = Positions.relativeSeat(effect.position, viewerPos, seatCount)
            val center = layout.seatPositions[slot] ?: layout.trickClusterCenter
            AnimatedSpritePopup(
                assetPath = "images/rainbow1.png",
                desc = "Rainbow",
                center = center,
                sizeDp = 92f,
                holdMs = 2000L,
                onFinished = onFinished,
            )
        }
        is TableVisualEffect.TrickSweep -> {
            val slot = Positions.relativeSeat(effect.winnerPosition, viewerPos, seatCount)
            val dest = layout.seatPositions[slot] ?: layout.trickClusterCenter
            val progress = remember { Animatable(0f) }
            LaunchedEffect(effect.id) {
                try {
                    progress.animateTo(1f, tween(380, easing = FastOutLinearInEasing))
                } finally {
                    onFinished()
                }
            }
            val t = progress.value
            val scale = 1f - 0.5f * t
            val alpha = 1f - t
            for (entry in effect.cards) {
                val fromSlot = Positions.relativeSeat(entry.position, viewerPos, seatCount)
                val from = layout.trickSlots[fromSlot] ?: layout.trickClusterCenter
                val curX = from.x + (dest.x - from.x) * t
                val curY = from.y + (dest.y - from.y) * t
                PlayingCardView(
                    card = entry.card,
                    modifier = Modifier
                        .offset {
                            IntOffset(
                                ((curX - layout.trickCardWidth / 2f) * density).roundToInt(),
                                ((curY - layout.trickCardHeight / 2f) * density).roundToInt(),
                            )
                        }
                        .size(layout.trickCardWidth.dp, layout.trickCardHeight.dp)
                        .scale(scale)
                        .alpha(alpha)
                        .zIndex(210f),
                )
            }
        }
    }
}

@Composable
internal fun AnimatedSpritePopup(
    assetPath: String,
    desc: String,
    center: TablePoint,
    sizeDp: Float,
    holdMs: Long,
    onFinished: () -> Unit,
) {
    val scale = remember { Animatable(0.4f) }
    val alpha = remember { Animatable(0f) }
    // Drive scale and alpha in separate Animatables without cross-mutating alpha (M2: avoids MutatorMutex
    // cancellation under MotionDurationScale == 0 or slow frames), and guarantee onFinished() via finally.
    LaunchedEffect(assetPath, center) {
        scale.animateTo(1.15f, tween(300, easing = FastOutSlowInEasing))
    }
    LaunchedEffect(assetPath, holdMs) {
        try {
            alpha.animateTo(1f, tween(260))
            delay(holdMs)
            alpha.animateTo(0f, tween(450))
        } finally {
            onFinished()
        }
    }
    BundledAssetImage(
        assetPath = assetPath,
        contentDescription = desc,
        modifier = Modifier
            .offset(x = (center.x - sizeDp / 2f).dp, y = (center.y - sizeDp / 2f).dp)
            .size(sizeDp.dp)
            .scale(scale.value)
            .alpha(alpha.value)
            .zIndex(250f),
    )
}
