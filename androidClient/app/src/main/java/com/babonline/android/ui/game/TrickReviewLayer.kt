package com.babonline.android.ui.game

import android.provider.Settings
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.babonline.android.model.Card
import com.babonline.android.model.Suit
import com.babonline.android.model.TableState
import com.babonline.android.table.TableChromeLayout
import com.babonline.android.table.TablePoint
import com.babonline.android.table.TableRect
import com.babonline.android.table.TrickReview
import com.babonline.android.table.TrickReviewMetrics
import com.babonline.android.table.TrickReviewModel
import com.babonline.android.table.TrickReviewPlace
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/**
 * Interactive overlay for looking back at tricks won this hand.
 * Mirrors iOS `Views/Game/TrickReviewLayer+iOS.swift`:
 * - One touch target over the whole pile block (tap opens latest / closes; slide after 8 dp steps
 *   with a light haptic tick and stays open on lift).
 * - One TalkBack button per reviewable pile row (`history.pile.team` / `opp` / `opp2`).
 * - Non-modal card next to the pile (no scrim, no Dialog/Popup; outside touch closes it without
 *   consuming the touch).
 */
@Composable
fun TrickReviewLayer(
    table: TableState,
    pileRect: TableRect,
    pileHitRect: TableRect,
    openKey: TrickReview.Key?,
    place: TrickReviewPlace?,
    onOpenKeyChange: (TrickReview.Key?) -> Unit,
    modifier: Modifier = Modifier,
) {
    val reviewable = remember(table) { TrickReview.reviewable(table) }
    val reviewableRows = remember(reviewable) {
        val have = reviewable.map { it.key.row }.toSet()
        TrickReview.Row.entries.filter { it in have }
    }
    val openItem = remember(table, openKey) { openKey?.let { TrickReview.item(table, it) } }

    val density = LocalDensity.current
    val haptic = LocalHapticFeedback.current
    val context = LocalContext.current
    val animationsOff = remember(context) {
        runCatching {
            Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
        }.getOrDefault(false)
    }

    var stepAnnouncement by remember { mutableStateOf("") }
    LaunchedEffect(openItem == null) {
        if (openItem == null) stepAnnouncement = ""
    }

    val latestTable by rememberUpdatedState(table)
    val latestPile by rememberUpdatedState(pileRect)
    val latestHit by rememberUpdatedState(pileHitRect)
    val latestOpenKey by rememberUpdatedState(openKey)
    val latestOnOpenKeyChange by rememberUpdatedState(onOpenKeyChange)

    fun toggleRow(row: TrickReview.Row) {
        if (latestOpenKey?.row == row) {
            latestOnOpenKeyChange(null)
        } else {
            val latest = TrickReview.latest(row, latestTable)
            if (latest != null) {
                latestOnOpenKeyChange(latest)
                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            }
        }
    }

    fun stepTo(key: TrickReview.Key) {
        latestOnOpenKeyChange(key)
        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
        TrickReview.item(latestTable, key)?.let { item ->
            val model = TrickReviewModel.from(item, latestTable)
            stepAnnouncement = "${model.label}. ${model.value}"
        }
    }

    Box(modifier = modifier.fillMaxSize()) {
        // 1. Pile touch target & per-row TalkBack buttons (only installed when viewer may inspect a trick)
        if (reviewable.isNotEmpty()) {
            Box(
                modifier = Modifier
                    .offset(x = pileHitRect.left.dp, y = pileHitRect.top.dp)
                    .size(width = pileHitRect.width.dp, height = pileHitRect.height.dp)
                    .clearAndSetSemantics {}
                    .pointerInput(Unit) {
                        val slideThresholdPx = with(density) { TableChromeLayout.TRICK_REVIEW_SLIDE_DP.dp.toPx() }
                        awaitEachGesture {
                            val down = awaitFirstDown(requireUnconsumed = false)
                            down.consume()
                            val startPos = down.position
                            var sliding = false
                            while (true) {
                                val event = awaitPointerEvent()
                                val change = event.changes.firstOrNull { it.id == down.id } ?: break
                                if (!change.pressed) {
                                    change.consume()
                                    if (!sliding) {
                                        val pDp = TablePoint(
                                            latestHit.left + startPos.x / density.density,
                                            latestHit.top + startPos.y / density.density,
                                        )
                                        val row = TrickReview.keyAt(pDp, latestTable, latestPile)?.row
                                        if (row != null) toggleRow(row)
                                    }
                                    break
                                }
                                if (!sliding && (change.position - startPos).getDistance() >= slideThresholdPx) {
                                    sliding = true
                                }
                                if (sliding) {
                                    change.consume()
                                    val pDp = TablePoint(
                                        latestHit.left + change.position.x / density.density,
                                        latestHit.top + change.position.y / density.density,
                                    )
                                    val key = TrickReview.keyAt(pDp, latestTable, latestPile)
                                    if (key != null && key != latestOpenKey) {
                                        latestOnOpenKeyChange(key)
                                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    }
                                }
                            }
                        }
                    },
            )

            // One TalkBack button per reviewable pile row, over its row's won slots
            for (row in reviewableRows) {
                val rowTricks = reviewable.filter { it.key.row == row }
                val rowRect = TableChromeLayout.trickRowRect(pileRect, table.mode, row, rowTricks.size)
                val label = TrickReview.pileLabel(row, table)
                val clickLabel = if (openItem?.key?.row == row) "Close the trick" else "Show the latest trick"
                Box(
                    modifier = Modifier
                        .offset(x = rowRect.left.dp, y = rowRect.top.dp)
                        .size(width = rowRect.width.dp, height = rowRect.height.dp)
                        .semantics {
                            testTag = "history.pile.${row.tag}"
                            contentDescription = label
                            stateDescription = "${rowTricks.size}"
                            role = Role.Button
                            onClick(label = clickLabel) {
                                toggleRow(row)
                                true
                            }
                        },
                )
            }
        }

        // 2. White 2 dp ring on the pile slot of the trick currently on show + the review card
        if (openItem != null && place != null) {
            val slot = TableChromeLayout.trickSlotRect(pileRect, table.mode, openItem.key.row, openItem.key.index)
            Box(
                modifier = Modifier
                    .offset(x = (slot.left - 1f).dp, y = (slot.top - 1f).dp)
                    .size(width = (slot.width + 2f).dp, height = (slot.height + 2f).dp)
                    .border(2.dp, BabPalette.TextPrimary, RoundedCornerShape(2.dp))
                    .clearAndSetSemantics {},
            )

            val model = remember(openItem, table) { TrickReviewModel.from(openItem, table) }
            val showArrows = reviewable.size > 1
            val prevKey = remember(openItem.key, table) { TrickReview.step(openItem.key, -1, table) }
            val nextKey = remember(openItem.key, table) { TrickReview.step(openItem.key, 1, table) }

            val titleFocusRequester = remember { FocusRequester() }
            LaunchedEffect(Unit) {
                runCatching { titleFocusRequester.requestFocus() }
            }

            val enterAlpha = remember { Animatable(if (animationsOff) 1f else 0f) }
            val enterScale = remember { Animatable(if (animationsOff) 1f else 0.94f) }
            LaunchedEffect(Unit) {
                if (!animationsOff) {
                    enterAlpha.animateTo(1f, tween(durationMillis = 150, easing = FastOutSlowInEasing))
                }
            }
            LaunchedEffect(Unit) {
                if (!animationsOff) {
                    enterScale.animateTo(1f, tween(durationMillis = 150, easing = FastOutSlowInEasing))
                }
            }

            TrickReviewCard(
                model = model,
                metrics = place.metrics,
                showArrows = showArrows,
                onPrevious = prevKey?.let { key -> { stepTo(key) } },
                onNext = nextKey?.let { key -> { stepTo(key) } },
                titleFocusRequester = titleFocusRequester,
                modifier = Modifier
                    .offset(x = place.rect.left.dp, y = place.rect.top.dp)
                    .size(width = place.rect.width.dp, height = place.rect.height.dp)
                    .graphicsLayer {
                        alpha = enterAlpha.value
                        scaleX = enterScale.value
                        scaleY = enterScale.value
                    },
            )
        }

        // 3. Always-composed live region for arrow-step TalkBack announcements
        Box(
            modifier = Modifier
                .size(1.dp)
                .semantics {
                    testTag = "trickReview.announcer"
                    liveRegion = LiveRegionMode.Polite
                    contentDescription = stepAnnouncement
                },
        )
    }
}

@Composable
private fun TrickReviewCard(
    model: TrickReviewModel,
    metrics: TrickReviewMetrics,
    showArrows: Boolean,
    onPrevious: (() -> Unit)?,
    onNext: (() -> Unit)?,
    titleFocusRequester: FocusRequester,
    modifier: Modifier = Modifier,
) {
    val density = LocalDensity.current
    val lineDp = (16f * density.fontScale.coerceAtLeast(1f)).dp

    Surface(
        color = BabPalette.Surface1,
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, BabPalette.LineStrong),
        shadowElevation = 8.dp,
        modifier = modifier.testTag("trickReview"),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxSize(),
        ) {
            if (showArrows) {
                TrickReviewArrowButton(
                    isPrevious = true,
                    widthDp = metrics.arrow,
                    onClick = onPrevious,
                )
            }

            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center,
                modifier = Modifier
                    .weight(1f)
                    .fillMaxHeight()
                    // Consume touches on the non-button card body so taps never leak to felt/seats below
                    .pointerInput(Unit) {
                        awaitPointerEventScope {
                            while (true) {
                                val event = awaitPointerEvent(PointerEventPass.Main)
                                event.changes.forEach { it.consume() }
                            }
                        }
                    }
                    .padding(
                        vertical = metrics.pad.dp,
                        horizontal = if (showArrows) 0.dp else metrics.pad.dp,
                    ),
            ) {
                // Title line: "Trick 3" (semibold) + "Won by hal" (secondary)
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    modifier = Modifier
                        .height(lineDp)
                        .focusRequester(titleFocusRequester)
                        .focusable()
                        .clearAndSetSemantics {
                            testTag = "trickReview.title"
                            heading()
                            contentDescription = model.label
                        },
                ) {
                    Text(
                        text = "Trick ${model.number}",
                        color = BabPalette.TextPrimary,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        softWrap = false,
                    )
                    Text(
                        text = "Won by ${model.winner}",
                        color = BabPalette.TextSecondary,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Normal,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }

                Spacer(modifier = Modifier.height(metrics.titleGap.dp))

                // Cards in play order, each over its player's name
                Row(
                    horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.Top,
                ) {
                    model.cards.forEachIndexed { idx, played ->
                        TrickReviewPlayedColumn(
                            played = played,
                            index = idx,
                            metrics = metrics,
                            lineHeightDp = lineDp.value,
                        )
                    }
                }
            }

            if (showArrows) {
                TrickReviewArrowButton(
                    isPrevious = false,
                    widthDp = metrics.arrow,
                    onClick = onNext,
                )
            }
        }
    }
}

@Composable
private fun TrickReviewArrowButton(
    isPrevious: Boolean,
    widthDp: Float,
    onClick: (() -> Unit)?,
) {
    val enabled = onClick != null
    val desc = if (isPrevious) "Earlier trick" else "Later trick"
    val tag = if (isPrevious) "trickReview.previous" else "trickReview.next"
    val icon = if (isPrevious) Icons.AutoMirrored.Filled.KeyboardArrowLeft else Icons.AutoMirrored.Filled.KeyboardArrowRight

    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .width(widthDp.dp)
            .fillMaxHeight()
            .semantics {
                testTag = tag
                contentDescription = desc
                role = Role.Button
            }
            .then(
                if (enabled) {
                    Modifier.clickable(enabled = true, onClick = { onClick?.invoke() })
                } else {
                    // Disabled arrows stay unclickable for TalkBack while blocking taps to felt below
                    Modifier
                        .clickable(enabled = false, onClick = {})
                        .pointerInput(Unit) {
                            awaitPointerEventScope {
                                while (true) {
                                    val event = awaitPointerEvent(PointerEventPass.Main)
                                    event.changes.forEach { it.consume() }
                                }
                            }
                        }
                },
            ),
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = if (enabled) BabPalette.TextPrimary else BabPalette.TextDim.copy(alpha = 0.4f),
            modifier = Modifier.size(20.dp),
        )
    }
}

@Composable
private fun TrickReviewPlayedColumn(
    played: TrickReviewModel.Played,
    index: Int,
    metrics: TrickReviewMetrics,
    lineHeightDp: Float,
) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(metrics.nameGap.dp),
        modifier = Modifier
            .width(metrics.column.dp)
            .clearAndSetSemantics {
                testTag = "trickReview.card.$index"
                contentDescription = played.spoken
            },
    ) {
        Box(
            modifier = Modifier
                .size(width = metrics.cardWidth.dp, height = metrics.cardHeight.dp)
                .then(
                    if (played.won) {
                        // Gold ring drawn outside the white face so it never covers the rank
                        Modifier.drawBehind {
                            val strokePx = 2.5.dp.toPx()
                            val outset = 2.dp.toPx()
                            drawRoundRect(
                                color = BabPalette.Gold,
                                topLeft = Offset(-outset, -outset),
                                size = Size(size.width + outset * 2f, size.height + outset * 2f),
                                cornerRadius = CornerRadius(7.dp.toPx(), 7.dp.toPx()),
                                style = Stroke(width = strokePx),
                            )
                        }
                    } else {
                        Modifier
                    },
                ),
        ) {
            TrickReviewCardFace(
                card = played.card,
                cardWidthDp = metrics.cardWidth,
                modifier = Modifier.fillMaxSize(),
            )
        }

        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(2.dp),
            modifier = Modifier
                .widthIn(max = (metrics.column - 4f).coerceAtLeast(24f).dp)
                .height(lineHeightDp.dp),
        ) {
            if (played.led) {
                LeadTriangleGlyph(
                    color = BabPalette.TextSecondary,
                    modifier = Modifier.size(width = 6.dp, height = 7.dp),
                )
            }
            Text(
                text = played.name,
                color = if (played.won) BabPalette.Gold else BabPalette.TextPrimary,
                fontSize = 11.sp,
                fontWeight = if (played.won) FontWeight.SemiBold else FontWeight.Normal,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun LeadTriangleGlyph(color: Color, modifier: Modifier = Modifier) {
    Canvas(modifier = modifier) {
        val path = Path().apply {
            moveTo(0f, 0f)
            lineTo(size.width, size.height / 2f)
            lineTo(0f, size.height)
            close()
        }
        drawPath(path, color = color)
    }
}

/**
 * Small readable card face for trick review: solid white card with large rank and large vector
 * suit symbol (or 5-pointed star for Jokers), in the four-colour deck's white-face inks.
 */
@Composable
internal fun TrickReviewCardFace(
    card: Card,
    cardWidthDp: Float,
    modifier: Modifier = Modifier,
) {
    val ink = trickReviewCardInk(card)
    val rankText = card.rank.display
    val density = LocalDensity.current
    // Keep rank proportional inside the fixed card box even at large system font scales
    val rankFontSp = with(density) {
        val frac = if (rankText.length > 1) 0.44f else 0.50f
        (cardWidthDp * frac).dp.toSp()
    }
    val suitSizeDp = (cardWidthDp * 0.44f).dp
    val shape = RoundedCornerShape(5.dp)

    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
        modifier = modifier
            .clip(shape)
            .background(BabPalette.CardFace, shape)
            .border(0.5.dp, BabPalette.CardBorder, shape)
            .padding(horizontal = 2.dp, vertical = 2.dp),
    ) {
        Text(
            text = rankText,
            color = ink,
            fontSize = rankFontSp,
            lineHeight = rankFontSp,
            fontWeight = FontWeight.Bold,
            letterSpacing = if (rankText.length > 1) (-0.6).sp else 0.sp,
            maxLines = 1,
            softWrap = false,
        )
        Spacer(modifier = Modifier.height(2.dp))
        SuitVectorGlyph(
            suit = if (card.isJoker) Suit.JOKER else card.suit,
            color = ink,
            modifier = Modifier.size(suitSizeDp),
        )
    }
}

internal fun trickReviewCardInk(card: Card): Color = when {
    card.isJoker -> if (card.isHiJoker) BabPalette.CardRed else BabPalette.CardBlack
    card.suit == Suit.SPADES -> BabPalette.CardBlack
    card.suit == Suit.HEARTS -> BabPalette.CardRed
    card.suit == Suit.DIAMONDS -> BabPalette.CardBlue
    card.suit == Suit.CLUBS -> BabPalette.CardGreen
    else -> BabPalette.CardBlack
}

/** Crisp geometric suit paths matching `CardBitmapCache.drawSuitPath`, plus a 5-point star for Jokers. */
@Composable
private fun SuitVectorGlyph(
    suit: Suit,
    color: Color,
    modifier: Modifier = Modifier,
) {
    Canvas(modifier = modifier) {
        val cx = size.width / 2f
        val cy = size.height / 2f
        val r = minOf(size.width, size.height) / 2f
        val p = Path()
        when (suit) {
            Suit.DIAMONDS -> {
                val w = r * 0.78f
                val h = r * 0.98f
                p.moveTo(cx, cy - h)
                p.quadraticTo(cx + w * 0.42f, cy - h * 0.32f, cx + w, cy)
                p.quadraticTo(cx + w * 0.42f, cy + h * 0.32f, cx, cy + h)
                p.quadraticTo(cx - w * 0.42f, cy + h * 0.32f, cx - w, cy)
                p.quadraticTo(cx - w * 0.42f, cy - h * 0.32f, cx, cy - h)
                p.close()
                drawPath(p, color = color)
            }
            Suit.HEARTS -> {
                val w = r * 0.94f
                val h = r * 0.92f
                p.moveTo(cx, cy + h)
                p.cubicTo(cx - w * 0.15f, cy + h * 0.52f, cx - w, cy + h * 0.18f, cx - w, cy - h * 0.34f)
                p.cubicTo(cx - w, cy - h * 0.95f, cx - w * 0.15f, cy - h * 0.98f, cx, cy - h * 0.38f)
                p.cubicTo(cx + w * 0.15f, cy - h * 0.98f, cx + w, cy - h * 0.95f, cx + w, cy - h * 0.34f)
                p.cubicTo(cx + w, cy + h * 0.18f, cx + w * 0.15f, cy + h * 0.52f, cx, cy + h)
                p.close()
                drawPath(p, color = color)
            }
            Suit.SPADES -> {
                val w = r * 0.92f
                val h = r * 0.96f
                p.moveTo(cx, cy - h)
                p.cubicTo(cx + w * 0.16f, cy - h * 0.54f, cx + w, cy - h * 0.12f, cx + w, cy + h * 0.30f)
                p.cubicTo(cx + w, cy + h * 0.72f, cx + w * 0.34f, cy + h * 0.78f, cx + w * 0.12f, cy + h * 0.46f)
                p.lineTo(cx + w * 0.14f, cy + h * 0.62f)
                p.quadraticTo(cx + w * 0.20f, cy + h * 0.88f, cx + w * 0.36f, cy + h * 0.96f)
                p.lineTo(cx - w * 0.36f, cy + h * 0.96f)
                p.quadraticTo(cx - w * 0.20f, cy + h * 0.88f, cx - w * 0.14f, cy + h * 0.62f)
                p.lineTo(cx - w * 0.12f, cy + h * 0.46f)
                p.cubicTo(cx - w * 0.34f, cy + h * 0.78f, cx - w, cy + h * 0.72f, cx - w, cy + h * 0.30f)
                p.cubicTo(cx - w, cy - h * 0.12f, cx - w * 0.16f, cy - h * 0.54f, cx, cy - h)
                p.close()
                drawPath(p, color = color)
            }
            Suit.CLUBS -> {
                val lobeR = r * 0.43f
                drawCircle(color = color, radius = lobeR, center = Offset(cx, cy - r * 0.44f))
                drawCircle(color = color, radius = lobeR, center = Offset(cx - r * 0.47f, cy + r * 0.12f))
                drawCircle(color = color, radius = lobeR, center = Offset(cx + r * 0.47f, cy + r * 0.12f))
                drawCircle(color = color, radius = r * 0.26f, center = Offset(cx, cy))
                p.moveTo(cx, cy + r * 0.10f)
                p.lineTo(cx + r * 0.12f, cy + r * 0.55f)
                p.quadraticTo(cx + r * 0.18f, cy + r * 0.84f, cx + r * 0.36f, cy + r * 0.96f)
                p.lineTo(cx - r * 0.36f, cy + r * 0.96f)
                p.quadraticTo(cx - r * 0.18f, cy + r * 0.84f, cx - r * 0.12f, cy + r * 0.55f)
                p.close()
                drawPath(p, color = color)
            }
            Suit.JOKER -> {
                val outerR = r * 0.95f
                val innerR = r * 0.42f
                for (i in 0 until 10) {
                    val angle = -PI / 2.0 + i * PI / 5.0
                    val rad = if (i % 2 == 0) outerR else innerR
                    val x = cx + (rad * cos(angle)).toFloat()
                    val y = cy + (rad * sin(angle)).toFloat()
                    if (i == 0) p.moveTo(x, y) else p.lineTo(x, y)
                }
                p.close()
                drawPath(p, color = color)
            }
        }
    }
}
