@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)

package com.babonline.android.ui.profile

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusTarget
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.isTraversalGroup
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import kotlin.math.roundToInt
import com.babonline.android.model.GameHistory
import com.babonline.android.model.ScorecardLedger
import com.babonline.android.store.GameHistoryListPhase
import com.babonline.android.store.GameHistoryUiState
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import com.babonline.android.theme.suitColorOnDark
import com.babonline.android.ui.game.ScorecardLedgerTable
import com.babonline.android.ui.game.scorecardInkColor
import com.babonline.android.ui.game.teamColorFor

private sealed interface HistoryStep {
    data object ListPage : HistoryStep
    data class GamePage(val gameId: String) : HistoryStep
    data class HandPage(val gameId: String, val handIndex: Int) : HistoryStep
}

@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
fun GameHistorySheet(
    historyState: GameHistoryUiState,
    onRequestList: () -> Unit,
    onRequestMore: (Boolean) -> Unit,
    onOpenDetail: (String) -> Unit,
    onRequestDetail: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    var step by remember { mutableStateOf<HistoryStep>(HistoryStep.ListPage) }

    fun stepBackOrDismiss() {
        when (val s = step) {
            is HistoryStep.HandPage -> step = HistoryStep.GamePage(s.gameId)
            is HistoryStep.GamePage -> step = HistoryStep.ListPage
            HistoryStep.ListPage -> onDismiss()
        }
    }

    // Rendered as an in-window modal sheet overlay inside the Activity's own OnBackPressedDispatcher
    // so BackHandler reliably steps up one level on ALL Android versions including Android 16 / targetSdk 36
    // (avoiding Material3 1.3.2 ModalBottomSheetDialogLayout's priority-0 OnBackInvokedCallback override, `social-8`).
    BackHandler { stepBackOrDismiss() }

    var dragOffsetPx by remember { mutableFloatStateOf(0f) }
    val density = LocalDensity.current
    val dismissThresholdPx = with(density) { 120.dp.toPx() }
    val dismissFlingPxPerSec = with(density) { 450.dp.toPx() }
    // Focus containment for keyboard/D-pad & TalkBack (r3-social-3)
    val sheetFocusRequester = remember { FocusRequester() }
    LaunchedEffect(Unit) {
        runCatching { sheetFocusRequester.requestFocus() }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .zIndex(700f)
            .focusRequester(sheetFocusRequester)
            .focusProperties {
                onExit = { cancelFocusChange() }
            }
            .focusGroup()
            .focusTarget()
            .semantics { isTraversalGroup = true },
        contentAlignment = Alignment.BottomCenter,
    ) {
        // Scrim uses pointerInput (not clickable) so TalkBack never exposes an unlabelled full-screen clickable node (r3-social-1).
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(BabPalette.Scrim.copy(alpha = 0.6f))
                .pointerInput(Unit) {
                    detectTapGestures { onDismiss() }
                },
        )
        Surface(
            color = BabPalette.Surface1,
            contentColor = BabPalette.TextPrimary,
            shape = RoundedCornerShape(topStart = BabRadius.lg, topEnd = BabRadius.lg),
            shadowElevation = 16.dp,
            modifier = Modifier
                .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal))
                .widthIn(max = 640.dp)
                .fillMaxWidth()
                .fillMaxHeight(0.92f)
                .offset { IntOffset(0, dragOffsetPx.roundToInt().coerceAtLeast(0)) }
                // Listen in Final pass without consuming so inner taps/scrolls work with finger movement (B2/r3-social-1).
                .pointerInput(Unit) {
                    awaitPointerEventScope {
                        while (true) {
                            awaitPointerEvent(PointerEventPass.Final)
                        }
                    }
                },
        ) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .navigationBarsPadding(),
            ) {
                // Full header (handle + title bar) accepts swipe-down-to-dismiss with density-scaled fling velocity (r3-social-3).
                val headerDragMod = Modifier.draggable(
                    orientation = Orientation.Vertical,
                    state = rememberDraggableState { delta ->
                        dragOffsetPx = (dragOffsetPx + delta).coerceAtLeast(0f)
                    },
                    onDragStopped = { velocity ->
                        if (dragOffsetPx > dismissThresholdPx || velocity > dismissFlingPxPerSec) {
                            onDismiss()
                        } else {
                            dragOffsetPx = 0f
                        }
                    },
                )
                Column(modifier = Modifier.fillMaxWidth().then(headerDragMod)) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(top = 10.dp, bottom = 6.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(
                            modifier = Modifier
                                .size(width = 36.dp, height = 4.dp)
                                .background(BabPalette.LineStrong, RoundedCornerShape(2.dp)),
                        )
                    }
                // Top bar
                val title = when (val s = step) {
                    HistoryStep.ListPage -> "Game History"
                    is HistoryStep.GamePage -> "Game"
                    is HistoryStep.HandPage -> {
                        val m = historyState.details[s.gameId]?.let { GameHistory.hand(it, s.handIndex) }
                        m?.place ?: "Hand"
                    }
                }
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 8.dp, vertical = 4.dp),
                ) {
                if (step != HistoryStep.ListPage) {
                    IconButton(
                        onClick = {
                            step = when (val s = step) {
                                is HistoryStep.HandPage -> HistoryStep.GamePage(s.gameId)
                                else -> HistoryStep.ListPage
                            }
                        },
                    ) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back", tint = BabPalette.TextPrimary)
                    }
                } else {
                    Spacer(Modifier.width(8.dp))
                }
                Text(
                    text = title,
                    style = MaterialTheme.typography.titleLarge,
                    color = BabPalette.TextPrimary,
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = onDismiss) {
                    Text("Done", color = BabPalette.Primary, fontWeight = FontWeight.SemiBold)
                }
            }
            }
            HorizontalDivider(color = BabPalette.LineSubtle)

            when (val s = step) {
                HistoryStep.ListPage -> GameHistoryListBody(
                    state = historyState,
                    onRetryList = onRequestList,
                    onRequestMore = onRequestMore,
                    onOpenGame = { id ->
                        onOpenDetail(id)
                        step = HistoryStep.GamePage(id)
                    },
                    modifier = Modifier.weight(1f),
                )
                is HistoryStep.GamePage -> GameHistoryGameBody(
                    gameId = s.gameId,
                    state = historyState,
                    onRetry = { onRequestDetail(s.gameId) },
                    onOpenHand = { idx -> step = HistoryStep.HandPage(s.gameId, idx) },
                    modifier = Modifier.weight(1f),
                )
                is HistoryStep.HandPage -> GameHistoryHandBody(
                    gameId = s.gameId,
                    handIndex = s.handIndex,
                    state = historyState,
                    onRetry = { onRequestDetail(s.gameId) },
                    onStepHand = { next -> step = HistoryStep.HandPage(s.gameId, next) },
                    modifier = Modifier.weight(1f),
                )
            }
            }
        }
    }
}

@Composable
private fun GameHistoryListBody(
    state: GameHistoryUiState,
    onRetryList: () -> Unit,
    onRequestMore: (Boolean) -> Unit,
    onOpenGame: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    when (val p = state.phase) {
        GameHistoryListPhase.Loading -> HistoryLoadingView(modifier)
        is GameHistoryListPhase.Failed -> HistoryFailureView(p.message, onRetryList, modifier)
        GameHistoryListPhase.Loaded -> {
            if (state.games.isEmpty()) {
                Box(modifier = modifier.fillMaxWidth().padding(28.dp), contentAlignment = Alignment.Center) {
                    Text(
                        text = com.babonline.android.store.GameHistoryStore.EMPTY,
                        color = BabPalette.TextSecondary,
                        fontSize = 14.sp,
                        textAlign = TextAlign.Center,
                    )
                }
            } else {
                LazyColumn(
                    modifier = modifier.fillMaxWidth(),
                    contentPadding = PaddingValues(14.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    itemsIndexed(state.games, key = { _, g -> g.gameId }) { idx, game ->
                        val row = remember(game) { GameHistory.listRow(game) }
                        if (idx == state.games.lastIndex) {
                            LaunchedEffect(game.gameId) { onRequestMore(false) }
                        }
                        Surface(
                            color = BabPalette.Surface2,
                            shape = RoundedCornerShape(BabRadius.md),
                            border = BorderStroke(1.dp, BabPalette.LineSubtle),
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { onOpenGame(game.gameId) },
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
                            ) {
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                                        HistoryResultLine(row = row, fontSize = 15.sp, modifier = Modifier.weight(1f))
                                        if (row.date.isNotEmpty()) {
                                            Spacer(Modifier.width(8.dp))
                                            Text(row.date, color = BabPalette.TextDim, fontSize = 12.sp)
                                        }
                                    }
                                    Text(
                                        text = row.who,
                                        color = BabPalette.TextSecondary,
                                        fontSize = 13.sp,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                Spacer(Modifier.width(6.dp))
                                Icon(Icons.Default.ChevronRight, null, tint = BabPalette.TextDim)
                            }
                        }
                    }

                    item(key = "history_footer") {
                        when {
                            state.moreFailure != null -> HistoryFailureView(
                                line = state.moreFailure,
                                onRetry = { onRequestMore(true) },
                                modifier = Modifier.fillMaxWidth(),
                            )
                            state.loadingMore -> HistoryLoadingView(Modifier.fillMaxWidth())
                            state.more -> OutlinedButton(
                                onClick = { onRequestMore(true) },
                                border = BorderStroke(1.dp, BabPalette.LineStrong),
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                Text("Show more", color = BabPalette.Primary, fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun GameHistoryGameBody(
    gameId: String,
    state: GameHistoryUiState,
    onRetry: () -> Unit,
    onOpenHand: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    val detail = state.details[gameId]
    val failure = state.detailFailures[gameId]
    when {
        detail != null -> {
            val row = remember(detail.game) { GameHistory.listRow(detail.game) }
            val sheet = remember(detail) { GameHistory.sheet(detail) }
            Column(
                modifier = modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Column(
                    modifier = Modifier.padding(horizontal = 16.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    HistoryResultLine(row = row, fontSize = 18.sp)
                    val subtitle = listOf(row.date, row.who).filter { it.isNotEmpty() }.joinToString(" \u00B7 ")
                    Text(subtitle, color = BabPalette.TextSecondary, fontSize = 13.sp)
                }
                Text(
                    text = "Tap a hand to see every trick.",
                    color = BabPalette.TextDim,
                    fontSize = 12.sp,
                    modifier = Modifier.padding(horizontal = 16.dp),
                )
                ScorecardLedgerTable(
                    model = sheet.model,
                    redeals = sheet.redeals,
                    onSelectRow = { r ->
                        sheet.indexByHandNo[r.handNo]?.let(onOpenHand)
                    },
                    scrollableVertical = false,
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(BabPalette.Surface0)
                        .padding(horizontal = 8.dp, vertical = 6.dp),
                )
                detail.coach?.let { moves ->
                    HistoryGameCoach(moves, onOpenHand, Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
                }
            }
        }
        failure != null -> HistoryFailureView(failure, onRetry, modifier)
        else -> HistoryLoadingView(modifier)
    }
}

@Composable
private fun GameHistoryHandBody(
    gameId: String,
    handIndex: Int,
    state: GameHistoryUiState,
    onRetry: () -> Unit,
    onStepHand: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    val detail = state.details[gameId]
    val model = remember(detail, handIndex) { detail?.let { GameHistory.hand(it, handIndex) } }
    if (model == null) {
        HistoryFailureView(com.babonline.android.store.GameHistoryStore.DETAIL_GONE, onRetry, modifier)
        return
    }

    val scroll = rememberScrollState()
    LaunchedEffect(handIndex) { scroll.scrollTo(0) }

    Column(modifier = modifier.fillMaxWidth()) {
        Column(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .verticalScroll(scroll)
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // Header
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("Hand of ${model.size}", color = BabPalette.TextPrimary, fontSize = 19.sp, fontWeight = FontWeight.Bold)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    model.trump?.let { t ->
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                            Text("Trump", color = BabPalette.TextSecondary, fontSize = 13.sp)
                            HistoryCardChip(face = t)
                        }
                    }
                    if (model.dealer.isNotEmpty()) {
                        Text("Dealer ${model.dealer}", color = BabPalette.TextSecondary, fontSize = 13.sp)
                    }
                }
            }

            // Dealt hands
            Surface(
                color = BabPalette.Surface2,
                shape = RoundedCornerShape(BabRadius.md),
                border = BorderStroke(1.dp, BabPalette.LineSubtle),
                modifier = Modifier.fillMaxWidth(),
            ) {
                Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    model.players.forEach { p ->
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            FlowRow(
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                                verticalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                Text(
                                    text = p.name,
                                    color = teamColorFor(p.colour),
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.SemiBold,
                                )
                                HistoryBidChip(cell = p.cell)
                                if (p.by != GameHistory.By.PLAYER) {
                                    HistoryMarkBadge(if (p.by == GameHistory.By.BOT) "bot" else "time")
                                }
                                Text("took ${p.took}", color = BabPalette.TextSecondary, fontSize = 12.sp)
                            }
                            FlowRow(
                                horizontalArrangement = Arrangement.spacedBy(3.dp),
                                verticalArrangement = Arrangement.spacedBy(3.dp),
                            ) {
                                p.dealt.forEach { face -> HistoryCardChip(face = face) }
                            }
                        }
                    }
                }
            }

            // Faults
            if (model.faults.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    model.faults.forEach { f ->
                        Text(f, color = BabPalette.DangerText, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                    }
                }
            }

            if (model.coach.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    HistoryCoachHeading()
                    HistoryCoachRows(model.coach)
                }
            }

            // Tricks table
            Surface(
                color = BabPalette.Surface2,
                shape = RoundedCornerShape(BabRadius.md),
                border = BorderStroke(1.dp, BabPalette.LineSubtle),
                modifier = Modifier.fillMaxWidth(),
            ) {
                Column(modifier = Modifier.padding(10.dp)) {
                    // Header row
                    Row(
                        verticalAlignment = Alignment.Bottom,
                        modifier = Modifier.fillMaxWidth().padding(bottom = 6.dp),
                    ) {
                        Text("#", color = BabPalette.TextDim, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.width(22.dp))
                        model.players.forEach { p ->
                            Text(
                                text = p.name,
                                color = teamColorFor(p.colour),
                                fontSize = 11.sp,
                                fontWeight = FontWeight.SemiBold,
                                textAlign = TextAlign.Center,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f).padding(horizontal = 2.dp),
                            )
                        }
                    }

                    model.tricks.forEach { trick ->
                        HorizontalDivider(color = BabPalette.LineSubtle)
                        Column(modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
                            Row(
                                verticalAlignment = Alignment.Top,
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                Text(
                                    text = "${trick.no}",
                                    color = BabPalette.TextDim,
                                    fontSize = 12.sp,
                                    modifier = Modifier.width(22.dp).padding(top = 3.dp),
                                )
                                trick.cells.forEach { cell ->
                                    Column(
                                        horizontalAlignment = Alignment.CenterHorizontally,
                                        verticalArrangement = Arrangement.spacedBy(2.dp),
                                        modifier = Modifier.weight(1f),
                                    ) {
                                        Row(verticalAlignment = Alignment.CenterVertically) {
                                            if (cell.led) {
                                                Icon(
                                                    Icons.Default.PlayArrow,
                                                    contentDescription = "Led",
                                                    tint = BabPalette.TextSecondary,
                                                    modifier = Modifier.size(11.dp),
                                                )
                                            }
                                            HistoryCardChip(face = cell.face, won = cell.won)
                                        }
                                        if (cell.auto) {
                                            HistoryMarkBadge("bot")
                                        }
                                    }
                                }
                            }
                            if (trick.note.isNotEmpty()) {
                                Text(
                                    text = trick.note,
                                    color = BabPalette.TextDim,
                                    fontSize = 11.sp,
                                    modifier = Modifier.padding(start = 22.dp, top = 2.dp),
                                )
                            }
                        }
                    }
                }
            }

            // Legend
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                    Icon(Icons.Default.PlayArrow, null, tint = BabPalette.TextSecondary, modifier = Modifier.size(12.dp))
                    Text("led the trick", color = BabPalette.TextDim, fontSize = 11.sp)
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text("gold", color = BabPalette.Gold, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                    Text("won it", color = BabPalette.TextDim, fontSize = 11.sp)
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    HistoryMarkBadge("bot")
                    Text("a bot played or bid for the player", color = BabPalette.TextDim, fontSize = 11.sp)
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    HistoryMarkBadge("time")
                    Text("the bid clock ran out", color = BabPalette.TextDim, fontSize = 11.sp)
                }
            }
        }

        // Bottom hand stepper bar
        HorizontalDivider(color = BabPalette.LineSubtle)
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier
                .fillMaxWidth()
                .background(BabPalette.Surface2)
                .padding(horizontal = 10.dp, vertical = 6.dp),
        ) {
            TextButton(
                onClick = { onStepHand(model.index - 1) },
                enabled = model.index > 0,
            ) {
                Icon(Icons.Default.ChevronLeft, null, modifier = Modifier.size(18.dp))
                Text("Previous", fontWeight = FontWeight.SemiBold)
            }
            Spacer(Modifier.weight(1f))
            Text(
                text = model.placeShort,
                color = BabPalette.TextSecondary,
                fontSize = 13.sp,
                fontWeight = FontWeight.Medium,
            )
            Spacer(Modifier.weight(1f))
            TextButton(
                onClick = { onStepHand(model.index + 1) },
                enabled = model.index < model.count - 1,
            ) {
                Text("Next", fontWeight = FontWeight.SemiBold)
                Icon(Icons.Default.ChevronRight, null, modifier = Modifier.size(18.dp))
            }
        }
    }
}

@Composable
private fun HistoryGameCoach(
    moves: List<GameHistory.CoachMove>,
    onOpenHand: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(modifier = modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        HistoryCoachHeading()
        Text(
            text = if (moves.isEmpty()) {
                "None of your choices cost much in this game."
            } else {
                "Your costliest choices, and what the Mary bot would do. " +
                    "The percentage is how much each one lowered your team's chance to win."
            },
            color = BabPalette.TextSecondary,
            fontSize = 13.sp,
        )
        if (moves.isNotEmpty()) HistoryCoachRows(moves, onOpenHand)
        Text("Only you can see this.", color = BabPalette.TextDim, fontSize = 12.sp)
    }
}

@Composable
private fun HistoryCoachHeading() {
    Text(
        text = "Coach",
        color = BabPalette.TextPrimary,
        fontSize = 16.sp,
        fontWeight = FontWeight.Bold,
        modifier = Modifier.semantics { heading() },
    )
}

/** The coach's moves, one row each; with [onOpenHand] a row is a button that opens its hand. */
@Composable
private fun HistoryCoachRows(
    moves: List<GameHistory.CoachMove>,
    onOpenHand: ((Int) -> Unit)? = null,
) {
    Surface(
        color = BabPalette.Surface2,
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, BabPalette.LineSubtle),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column {
            moves.forEachIndexed { i, move ->
                if (i > 0) HorizontalDivider(color = BabPalette.LineSubtle)
                val press = if (onOpenHand != null) {
                    Modifier.clickable(role = Role.Button) { onOpenHand(move.handIndex) }
                } else {
                    Modifier
                }
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .then(press)
                        .clearAndSetSemantics { contentDescription = move.spoken }
                        .heightIn(min = 48.dp)
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                ) {
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(move.place, color = BabPalette.TextSecondary, fontSize = 12.sp)
                        Text(
                            text = buildAnnotatedString {
                                appendCoachChoice(move.yours)
                                append(" ")
                                appendCoachChoice(move.marys)
                            },
                            color = BabPalette.TextPrimary,
                            fontSize = 14.sp,
                        )
                    }
                    Spacer(Modifier.width(10.dp))
                    Text(move.costText, color = BabPalette.DangerText, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                    if (onOpenHand != null) {
                        Spacer(Modifier.width(4.dp))
                        Icon(Icons.Default.ChevronRight, null, tint = BabPalette.TextDim, modifier = Modifier.size(18.dp))
                    }
                }
            }
        }
    }
}

private fun AnnotatedString.Builder.appendCoachChoice(choice: GameHistory.CoachChoice) {
    append("${choice.said} ")
    val ink = choice.face?.takeUnless { it.isJoker }?.let { suitColorOnDark(it.suit) } ?: BabPalette.TextPrimary
    withStyle(SpanStyle(color = ink, fontWeight = FontWeight.SemiBold)) { append(choice.what) }
    append(".")
}

@Composable
private fun HistoryResultLine(
    row: GameHistory.ListRow,
    fontSize: androidx.compose.ui.unit.TextUnit,
    modifier: Modifier = Modifier,
) {
    val resultColor = when (row.result) {
        GameHistory.Result.WON -> BabPalette.Success
        GameHistory.Result.LOST -> BabPalette.DangerText
        GameHistory.Result.TIED -> BabPalette.TextSecondary
    }
    val text = buildAnnotatedString {
        withStyle(SpanStyle(color = resultColor, fontWeight = FontWeight.Bold)) {
            append("${row.result.label} ")
        }
        withStyle(SpanStyle(color = teamColorFor(row.colours[0]), fontWeight = FontWeight.Bold)) {
            append(ScorecardLedger.scoreText(row.mine))
        }
        withStyle(SpanStyle(color = BabPalette.TextDim)) {
            append("\u00A0\u2013 ")
        }
        withStyle(SpanStyle(color = teamColorFor(row.colours[1]), fontWeight = FontWeight.Bold)) {
            append(ScorecardLedger.scoreText(row.theirs))
        }
    }
    Text(text = text, fontSize = fontSize, modifier = modifier)
}

@Composable
private fun HistoryCardChip(
    face: GameHistory.Face,
    won: Boolean = false,
) {
    val ink = if (face.isJoker) BabPalette.TextPrimary else suitColorOnDark(face.suit)
    Surface(
        color = BabPalette.Surface3,
        shape = RoundedCornerShape(6.dp),
        border = BorderStroke(if (won) 2.dp else 1.dp, if (won) BabPalette.Gold else BabPalette.LineSubtle),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center,
            modifier = Modifier
                .widthIn(min = 30.dp)
                .padding(horizontal = 4.dp, vertical = 2.dp),
        ) {
            Text(
                text = face.rank,
                color = ink,
                fontSize = if (face.isJoker) 10.sp else 12.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
            )
            Text(
                text = face.symbol,
                color = ink,
                fontSize = 11.sp,
                maxLines = 1,
            )
        }
    }
}

@Composable
private fun HistoryBidChip(cell: ScorecardLedger.Cell) {
    val textColor = if (cell.role == ScorecardLedger.Role.PLAIN) {
        BabPalette.TextSecondary
    } else {
        scorecardInkColor(cell.ink)
    }
    val bg = when (cell.role) {
        ScorecardLedger.Role.FAULT, ScorecardLedger.Role.BORE_SET -> BabPalette.DangerText.copy(alpha = 0.18f)
        else -> Color.Transparent
    }
    val border = when (cell.role) {
        ScorecardLedger.Role.BORE -> BorderStroke(1.5.dp, BabPalette.Primary)
        ScorecardLedger.Role.BORE_SET -> BorderStroke(1.5.dp, BabPalette.DangerText)
        else -> null
    }
    Surface(
        color = bg,
        shape = RoundedCornerShape(6.dp),
        border = border,
    ) {
        Text(
            text = "bid ${cell.bid ?: "\u2013"}",
            color = textColor,
            fontSize = 12.sp,
            fontWeight = if (cell.role == ScorecardLedger.Role.PLAIN) FontWeight.Normal else FontWeight.SemiBold,
            modifier = Modifier.padding(horizontal = if (cell.role == ScorecardLedger.Role.PLAIN) 0.dp else 5.dp, vertical = 1.dp),
        )
    }
}

@Composable
private fun HistoryMarkBadge(text: String) {
    Surface(
        color = Color.Transparent,
        shape = RoundedCornerShape(5.dp),
        border = BorderStroke(1.dp, BabPalette.LineStrong),
    ) {
        Text(
            text = text,
            color = BabPalette.TextDim,
            fontSize = 10.sp,
            fontWeight = FontWeight.SemiBold,
            modifier = Modifier.padding(horizontal = 4.dp, vertical = 1.dp),
        )
    }
}

@Composable
private fun HistoryLoadingView(modifier: Modifier = Modifier) {
    Box(modifier = modifier.fillMaxWidth().padding(28.dp), contentAlignment = Alignment.Center) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            CircularProgressIndicator(color = BabPalette.Primary, modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
            Text("Loading\u2026", color = BabPalette.TextSecondary, fontSize = 14.sp)
        }
    }
}

@Composable
private fun HistoryFailureView(
    line: String,
    onRetry: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
        modifier = modifier.fillMaxWidth().padding(24.dp),
    ) {
        Text(line, color = BabPalette.DangerText, fontSize = 14.sp, textAlign = TextAlign.Center)
        OutlinedButton(
            onClick = onRetry,
            border = BorderStroke(1.dp, BabPalette.LineStrong),
        ) {
            Text("Try again", color = BabPalette.TextPrimary, fontWeight = FontWeight.SemiBold)
        }
    }
}
