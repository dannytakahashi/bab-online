package com.babonline.android.ui.game

import android.os.SystemClock
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.EmojiEvents
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.babonline.android.model.*
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import com.babonline.android.theme.seatAccentColor
import com.babonline.android.theme.suitColorOnDark
import kotlinx.coroutines.delay
import kotlin.math.ceil
import kotlin.math.roundToInt

fun teamColorFor(colour: Int): Color = when (colour) {
    1 -> BabPalette.TeamA
    2 -> BabPalette.TeamB
    else -> BabPalette.Gold
}

fun scorecardInkColor(ink: ScorecardLedger.Ink): Color = when (ink) {
    ScorecardLedger.Ink.PLAIN -> BabPalette.TextPrimary
    ScorecardLedger.Ink.GOLD -> BabPalette.Gold
    ScorecardLedger.Ink.RED -> BabPalette.DangerText
    ScorecardLedger.Ink.GREEN -> BabPalette.Primary
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ScorecardSheet(
    table: TableState,
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = BabPalette.Surface1,
        contentColor = BabPalette.TextPrimary,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 10.dp, vertical = 6.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp)) {
                Text("Scorecard", style = MaterialTheme.typography.titleLarge, color = BabPalette.TextPrimary, modifier = Modifier.weight(1f))
                TextButton(onClick = onDismiss) { Text("Done", color = BabPalette.Primary, fontWeight = FontWeight.SemiBold) }
            }
            ScorecardTable(table = table, modifier = Modifier.heightIn(max = 520.dp))
            Spacer(Modifier.height(8.dp))
        }
    }
}

@Composable
fun ScorecardTable(
    table: TableState,
    modifier: Modifier = Modifier,
) {
    val model = remember(table.scorecard, table.seats, table.mode, table.myPosition, table.shoulderPosition, table.handNo, table.handSize, table.trump, table.dealer, table.phase) {
        ScorecardLedger.fromTableState(table)
    }
    ScorecardLedgerTable(model = model, autoScrollToEnd = true, modifier = modifier)
}

@Composable
fun ScorecardLedgerTable(
    model: ScorecardLedger.Model,
    redeals: Map<Int, List<ScorecardLedger.Redeal>> = emptyMap(),
    onSelectRow: ((ScorecardLedger.Row) -> Unit)? = null,
    scrollableVertical: Boolean = true,
    autoScrollToEnd: Boolean = false,
    modifier: Modifier = Modifier,
) {
    if (model.rows.isEmpty()) {
        Box(modifier = modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) {
            Text("No completed hands yet.", color = BabPalette.TextDim, fontSize = 14.sp)
        }
        return
    }

    val scrollH = rememberScrollState()
    BoxWithConstraints(modifier = modifier.fillMaxWidth()) {
        val availDp = maxWidth.value
        val idealDp = 40f + 48f + 46f * model.players.size + 52f * model.scoreColumns.size + (if (onSelectRow != null) 16f else 0f) + 12f
        val scale = if (availDp in 260f..idealDp) (availDp / idealDp).coerceIn(0.76f, 1f) else 1f
        val handW = (40f * scale).dp
        val dealerW = (48f * scale).dp
        val playerW = (46f * scale).dp
        val scoreW = (52f * scale).dp
        val chevronW = if (onSelectRow != null) 16.dp else 0.dp

        Column(modifier = Modifier.fillMaxWidth().horizontalScroll(scrollH)) {
        // Column headers row: a line in each pair's colour over its two players' names (no pair's
        // name on it: theirs under it say it); a bot's mark on its own line over its name, so
        // "Sharon" fits where "🤖 Sharon" would be cut
        val anyBot = model.players.any { ScorecardLedger.plainName(it.name) != it.name }
        val nameColumn: @Composable (ScorecardLedger.PlayerCol) -> Unit = { p ->
            val plain = ScorecardLedger.plainName(p.name)
            Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.width(playerW).padding(horizontal = 2.dp)) {
                if (anyBot) {
                    Text(text = if (plain != p.name) "\uD83E\uDD16" else "", fontSize = 9.sp, maxLines = 1)
                }
                Text(
                    text = plain,
                    color = teamColorFor(p.colour),
                    fontSize = 10.sp,
                    fontWeight = if (p.mine) FontWeight.Bold else FontWeight.SemiBold,
                    textAlign = TextAlign.Center,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        Row(
            verticalAlignment = Alignment.Bottom,
            modifier = Modifier
                .background(BabPalette.Surface2, RoundedCornerShape(topStart = 8.dp, topEnd = 8.dp))
                .padding(vertical = 6.dp, horizontal = 6.dp),
        ) {
            Text("Hand", color = BabPalette.TextSecondary, fontSize = 10.sp, fontWeight = FontWeight.Bold, modifier = Modifier.width(handW))
            Text("Dealer", color = BabPalette.TextSecondary, fontSize = 10.sp, fontWeight = FontWeight.Bold, maxLines = 1, modifier = Modifier.width(dealerW))
            if (model.solo || model.pairs.isEmpty()) {
                model.players.forEach { nameColumn(it) }
            } else {
                model.pairs.forEach { pair ->
                    Column(modifier = Modifier.width(playerW * pair.positions.size)) {
                        Box(
                            Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 2.dp)
                                .height(2.dp)
                                .background(teamColorFor(pair.colour)),
                        )
                        Spacer(Modifier.height(2.dp))
                        Row { model.players.filter { it.position in pair.positions }.forEach { nameColumn(it) } }
                    }
                }
            }
            model.scoreColumns.forEach { sc ->
                Column(horizontalAlignment = Alignment.End, modifier = Modifier.width(scoreW).padding(horizontal = 2.dp)) {
                    sc.lines.forEach { line ->
                        Text(
                            text = line,
                            color = teamColorFor(sc.colour),
                            fontSize = 10.sp,
                            fontWeight = FontWeight.Bold,
                            textAlign = TextAlign.End,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
            if (onSelectRow != null) {
                Spacer(Modifier.width(chevronW))
            }
        }
        HorizontalDivider(color = BabPalette.LineStrong)

        val rowContent: @Composable (ScorecardLedger.Row) -> Unit = { row ->
            // Redeals thrown away before this hand (Game History)
            redeals[row.handNo]?.forEach { rd ->
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .background(BabPalette.Surface0.copy(alpha = 0.7f))
                        .padding(vertical = 4.dp, horizontal = 6.dp),
                ) {
                    Text("${rd.handSize}", color = BabPalette.TextDim, fontSize = 11.sp, modifier = Modifier.width(handW))
                    Text("Redealt", color = BabPalette.TextDim, fontSize = 10.sp, maxLines = 1, modifier = Modifier.width(dealerW))
                    rd.bids.forEach { b ->
                        Text(
                            text = b,
                            color = BabPalette.TextDim,
                            fontSize = 11.sp,
                            textAlign = TextAlign.Center,
                            modifier = Modifier.width(playerW),
                        )
                    }
                    Spacer(Modifier.width(scoreW * model.scoreColumns.size + chevronW))
                }
                HorizontalDivider(color = BabPalette.LineSubtle.copy(alpha = 0.5f))
            }

            val clickableMod = if (onSelectRow != null && !row.current) {
                Modifier.clickable { onSelectRow(row) }
            } else {
                Modifier
            }
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .background(
                        when {
                            row.current -> BabPalette.Surface2.copy(alpha = 0.55f)
                            row.handNo % 2 == 0 -> BabPalette.Surface0
                            else -> BabPalette.Surface1
                        },
                    )
                    .testTag("scorecard_row_${row.handNo}")
                    .then(clickableMod)
                    .clearAndSetSemantics { contentDescription = row.spoken }
                    .padding(vertical = 6.dp, horizontal = 6.dp),
            ) {
                // Hand size + trump
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.width(handW)) {
                    Text("${row.hand.size}", color = BabPalette.TextPrimary, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                    if (row.hand.symbol.isNotEmpty()) {
                        Spacer(Modifier.width(3.dp))
                        val symColor = when {
                            row.hand.joker -> BabPalette.Gold
                            row.hand.suit != null -> suitColorOnDark(row.hand.suit)
                            else -> BabPalette.TextSecondary
                        }
                        Text(
                            text = row.hand.symbol,
                            color = symColor,
                            fontSize = if (row.hand.joker) 10.sp else 12.sp,
                            fontWeight = FontWeight.Bold,
                        )
                    }
                }

                // Dealer
                Text(
                    text = row.dealer,
                    color = BabPalette.TextDim,
                    fontSize = 11.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.width(dealerW).padding(end = 4.dp),
                )

                // Player cells
                row.cells.forEach { cell ->
                    ScorecardLedgerCellView(cell = cell, modifier = Modifier.width(playerW))
                }

                // Ledger score cells (delta above running total)
                val scores = row.scores
                if (scores != null) {
                    scores.forEach { sc ->
                        LedgerScoreCellView(score = sc, modifier = Modifier.width(scoreW))
                    }
                } else {
                    repeat(model.scoreColumns.size) {
                        Text(
                            text = "\u2013",
                            color = BabPalette.TextDim,
                            fontSize = 12.sp,
                            textAlign = TextAlign.End,
                            modifier = Modifier.width(scoreW).padding(end = 4.dp),
                        )
                    }
                }

                if (onSelectRow != null) {
                    Box(modifier = Modifier.width(chevronW), contentAlignment = Alignment.CenterEnd) {
                        if (!row.current) {
                            Icon(Icons.Default.ChevronRight, null, tint = BabPalette.TextDim, modifier = Modifier.size(15.dp))
                        }
                    }
                }
            }
            HorizontalDivider(color = BabPalette.LineSubtle)
        }

        if (scrollableVertical) {
            val listState = rememberLazyListState()
            if (autoScrollToEnd) {
                LaunchedEffect(model.rows.size) {
                    if (model.rows.isNotEmpty()) {
                        listState.scrollToItem(model.rows.lastIndex)
                    }
                }
            }
            LazyColumn(state = listState, modifier = Modifier.weight(1f, fill = false)) {
                items(model.rows, key = { if (it.current) 100 + it.handNo else it.handNo }) { row ->
                    rowContent(row)
                }
            }
        } else {
            Column {
                model.rows.forEach { row -> rowContent(row) }
            }
        }
        }
    }
}

@Composable
private fun ScorecardLedgerCellView(
    cell: ScorecardLedger.Cell,
    modifier: Modifier = Modifier,
) {
    val bg = when (cell.role) {
        ScorecardLedger.Role.FAULT, ScorecardLedger.Role.BORE_SET -> BabPalette.DangerText.copy(alpha = 0.18f)
        else -> Color.Transparent
    }
    val borderColor = when (cell.role) {
        ScorecardLedger.Role.BORE -> BabPalette.Primary
        ScorecardLedger.Role.BORE_SET -> BabPalette.DangerText
        else -> null
    }
    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier
            .padding(horizontal = 2.dp)
            .clip(RoundedCornerShape(5.dp))
            .background(bg)
            .then(if (borderColor != null) Modifier.border(1.2.dp, borderColor, RoundedCornerShape(5.dp)) else Modifier)
            .padding(vertical = 3.dp, horizontal = 2.dp),
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            if (cell.bid == null) {
                Text("\u2013", color = BabPalette.TextDim, fontSize = 11.sp)
            } else {
                val baseInk = scorecardInkColor(cell.ink)
                val tookInk = scorecardInkColor(cell.tookInk)
                val text = buildAnnotatedString {
                    withStyle(SpanStyle(color = baseInk)) {
                        append("${cell.bid}\u2192")
                    }
                    withStyle(SpanStyle(color = tookInk)) {
                        append(cell.took?.toString() ?: "\u2013")
                    }
                }
                Text(
                    text = text,
                    fontSize = 11.sp,
                    fontWeight = if (cell.role != ScorecardLedger.Role.PLAIN || cell.extra) FontWeight.Bold else FontWeight.Medium,
                    maxLines = 1,
                )
            }
            cell.forbidden?.let { f ->
                Text(
                    text = "$f",
                    color = BabPalette.DangerText,
                    fontSize = 9.sp,
                    textDecoration = TextDecoration.LineThrough,
                )
            }
        }
    }
}

@Composable
private fun LedgerScoreCellView(
    score: ScorecardLedger.ScoreCell,
    modifier: Modifier = Modifier,
) {
    Column(horizontalAlignment = Alignment.End, modifier = modifier.padding(horizontal = 2.dp)) {
        if (score.showDelta) {
            Text(
                text = ScorecardLedger.signed(score.delta),
                color = if (score.delta < 0) BabPalette.DangerText else BabPalette.TextDim,
                fontSize = 9.sp,
                maxLines = 1,
            )
        }
        Text(
            text = ScorecardLedger.scoreText(score.total),
            color = teamColorFor(score.colour),
            fontSize = 12.sp,
            fontWeight = FontWeight.Bold,
            maxLines = 1,
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GameEndOverlay(
    table: TableState,
    hasPlayAgainLobby: Boolean,
    onReturn: () -> Unit,
    tournamentCut: CutForABuckState? = null,
    myUsername: String = "",
    modifier: Modifier = Modifier,
) {
    val end = table.gameEnd ?: return
    var tabIndex by remember { mutableIntStateOf(0) }
    val hasScorecard = table.scorecard.isNotEmpty()
    val cutActive = tournamentCut?.active == true
    val isCutParticipant = remember(tournamentCut, myUsername) {
        if (tournamentCut == null || myUsername.isBlank()) false
        else tournamentCut.participants.any { it.equals(myUsername, ignoreCase = true) } ||
            tournamentCut.candidates.any { it.equals(myUsername, ignoreCase = true) } ||
            tournamentCut.alive.any { it.equals(myUsername, ignoreCase = true) }
    }
    var cutCountdownSec by remember(tournamentCut?.startsAtElapsedMs, tournamentCut?.closesAtElapsedMs, tournamentCut?.stage) {
        mutableStateOf<Int?>(null)
    }
    LaunchedEffect(cutActive, tournamentCut?.stage, tournamentCut?.startsAtElapsedMs, tournamentCut?.closesAtElapsedMs) {
        val cut = tournamentCut?.takeIf { it.active }
        if (cut == null) {
            cutCountdownSec = null
            return@LaunchedEffect
        }
        while (true) {
            val target = when (cut.stage) {
                CutStage.GATHER -> cut.startsAtElapsedMs
                CutStage.DRAWING -> cut.closesAtElapsedMs
                else -> null
            }
            cutCountdownSec = target?.let {
                val rem = it - SystemClock.elapsedRealtime()
                if (rem > 0L) ceil(rem / 1000.0).toInt() else 0
            }
            delay(250L)
        }
    }

    val (headline, headlineColor) = remember(end, table.myPosition, table.isPureSpectator, table.mode) {
        when {
            table.isPureSpectator || table.myPosition == null -> "Game Over" to BabPalette.TextPrimary
            table.mode == GameMode.GYB && end.gybWinners != null -> when {
                end.gybWinners.size == 1 && end.gybWinners.first() == table.myPosition -> "Victory!" to BabPalette.Success
                table.myPosition in end.gybWinners -> "TIE GAME" to BabPalette.Gold
                else -> "Defeat" to BabPalette.DangerText
            }
            else -> {
                val myTeam = Positions.teamOf(table.myPosition)
                val mine = if (myTeam == 1) end.score.team1 else end.score.team2
                val theirs = if (myTeam == 1) end.score.team2 else end.score.team1
                when {
                    mine > theirs -> "Victory!" to BabPalette.Success
                    mine < theirs -> "Defeat" to BabPalette.DangerText
                    else -> "TIE GAME" to BabPalette.Gold
                }
            }
        }
    }

    Box(
        modifier = modifier
            .fillMaxSize()
            .background(BabPalette.Scrim)
            // Listen in Final pass without consuming so child buttons/tabs work even with finger movement (B2)
            // while still blocking taps from reaching the felt behind the overlay and keeping TalkBack un-merged (r3-table-2).
            .pointerInput(Unit) {
                awaitPointerEventScope {
                    while (true) {
                        awaitPointerEvent(PointerEventPass.Final)
                    }
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        Surface(
            color = BabPalette.Surface1,
            shape = RoundedCornerShape(BabRadius.lg),
            border = BorderStroke(1.dp, BabPalette.LineStrong),
            shadowElevation = 16.dp,
            modifier = Modifier
                .padding(horizontal = if (tabIndex == 1) 10.dp else 16.dp, vertical = 16.dp)
                .widthIn(max = 460.dp)
                .fillMaxWidth()
                .heightIn(max = 640.dp),
        ) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp),
                modifier = Modifier.padding(horizontal = if (tabIndex == 1) 10.dp else 18.dp, vertical = 16.dp),
            ) {
                // D12: Summary / Scorecard segmented control FIRST at top, then result headline (matching ios-game-end.png)
                if (hasScorecard) {
                    SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                        SegmentedButton(
                            selected = tabIndex == 0,
                            onClick = { tabIndex = 0 },
                            shape = SegmentedButtonDefaults.itemShape(0, 2),
                        ) { Text("Summary") }
                        SegmentedButton(
                            selected = tabIndex == 1,
                            onClick = { tabIndex = 1 },
                            shape = SegmentedButtonDefaults.itemShape(1, 2),
                        ) { Text("Scorecard") }
                    }
                }

                Text(headline, color = headlineColor, fontSize = 30.sp, fontWeight = FontWeight.ExtraBold)

                if (tabIndex == 1 && hasScorecard) {
                    ScorecardTable(table = table, modifier = Modifier.weight(1f, fill = false))
                } else {
                    Column(
                        verticalArrangement = Arrangement.spacedBy(14.dp),
                        modifier = Modifier
                            .weight(1f, fill = false)
                            .verticalScroll(rememberScrollState()),
                    ) {
                        if (table.mode == GameMode.GYB && end.gybScores != null) {
                            Text("Get Your Bid", color = BabPalette.Gold, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                            val order = (1..3).sortedByDescending { end.gybScores.getOrElse(it - 1) { 0 } }
                            order.forEach { pos ->
                                val isWinner = end.gybWinners?.contains(pos) == true
                                val score = end.gybScores.getOrElse(pos - 1) { 0 }
                                val made = end.gybMade?.getOrElse(pos - 1) { 0 } ?: 0
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
                                ) {
                                    if (isWinner) {
                                        Icon(Icons.Default.EmojiEvents, null, tint = BabPalette.Gold, modifier = Modifier.size(18.dp))
                                        Spacer(Modifier.width(6.dp))
                                    }
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            table.ownerName(pos),
                                            color = seatAccentColor(pos, GameMode.GYB),
                                            fontWeight = FontWeight.Bold,
                                        )
                                        Text("Bids made $made of 13", color = BabPalette.TextDim, fontSize = 12.sp)
                                    }
                                    Text(
                                        text = "$score",
                                        color = if (isWinner) BabPalette.Success else BabPalette.TextPrimary,
                                        fontSize = 22.sp,
                                        fontWeight = FontWeight.ExtraBold,
                                    )
                                }
                            }
                        } else {
                            // D12: Classic final scores — names stacked over score, VS between, NO boxes (matching ios-game-end.png)
                            val team1Won = end.score.team1 > end.score.team2
                            val team2Won = end.score.team2 > end.score.team1
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
                            ) {
                                EndScoreColumn(
                                    name1 = table.ownerName(1),
                                    name2 = table.ownerName(3),
                                    score = end.score.team1,
                                    nameColor = BabPalette.TeamA,
                                    scoreColor = if (team1Won) BabPalette.Success else BabPalette.TextPrimary,
                                    modifier = Modifier.weight(1f),
                                )
                                Text(
                                    text = "VS",
                                    color = BabPalette.TextDim,
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    modifier = Modifier.padding(horizontal = 8.dp),
                                )
                                EndScoreColumn(
                                    name1 = table.ownerName(2),
                                    name2 = table.ownerName(4),
                                    score = end.score.team2,
                                    nameColor = BabPalette.TeamB,
                                    scoreColor = if (team2Won) BabPalette.Success else BabPalette.TextPrimary,
                                    modifier = Modifier.weight(1f),
                                )
                            }

                            // D12: Flat player stats table directly on card (no inner Surface box)
                            if (end.playerStats.isNotEmpty()) {
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                                    Row(modifier = Modifier.fillMaxWidth()) {
                                        Text("Player", color = BabPalette.TextDim, fontSize = 12.sp, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1.4f))
                                        Text("Bids", color = BabPalette.TextDim, fontSize = 12.sp, fontWeight = FontWeight.Medium, textAlign = TextAlign.End, modifier = Modifier.weight(0.55f))
                                        Text("Tricks", color = BabPalette.TextDim, fontSize = 12.sp, fontWeight = FontWeight.Medium, textAlign = TextAlign.End, modifier = Modifier.weight(0.65f))
                                        Text("Faults", color = BabPalette.TextDim, fontSize = 12.sp, fontWeight = FontWeight.Medium, textAlign = TextAlign.End, modifier = Modifier.weight(0.65f))
                                        Text("Avg HSI", color = BabPalette.TextDim, fontSize = 12.sp, fontWeight = FontWeight.Medium, textAlign = TextAlign.End, modifier = Modifier.weight(0.8f))
                                    }
                                    HorizontalDivider(color = BabPalette.LineSubtle)
                                    end.playerStats.forEach { st ->
                                        Row(modifier = Modifier.fillMaxWidth()) {
                                            Text(
                                                st.username,
                                                color = seatAccentColor(st.position, GameMode.CLASSIC),
                                                fontSize = 14.sp,
                                                fontWeight = FontWeight.SemiBold,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                modifier = Modifier.weight(1.4f),
                                            )
                                            Text("${st.totalBids}", color = BabPalette.TextPrimary, fontSize = 14.sp, textAlign = TextAlign.End, modifier = Modifier.weight(0.55f))
                                            Text("${st.totalTricks}", color = BabPalette.TextPrimary, fontSize = 14.sp, textAlign = TextAlign.End, modifier = Modifier.weight(0.65f))
                                            Text(
                                                "${st.setsCaused}",
                                                color = if (st.setsCaused > 0) BabPalette.DangerText else BabPalette.TextPrimary,
                                                fontSize = 14.sp,
                                                textAlign = TextAlign.End,
                                                modifier = Modifier.weight(0.65f),
                                            )
                                            Text("${st.avgHsi.roundToInt()}", color = BabPalette.TextPrimary, fontSize = 14.sp, textAlign = TextAlign.End, modifier = Modifier.weight(0.8f))
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                val isTournament = end.tournamentId != null || table.tournamentId != null
                val activeCut = tournamentCut?.takeIf { it.active }
                val cutInProgress = activeCut != null && activeCut.stage != CutStage.WINNER
                if (isTournament && activeCut != null) {
                    val statusLine = when (activeCut.stage) {
                        CutStage.GATHER -> cutCountdownSec?.let { "Cut for a buck starting in ${it}s" } ?: "Cut for a buck starting soon!"
                        CutStage.DRAWING -> cutCountdownSec?.let { "Cut for a buck — Round ${activeCut.round} (${it}s left)" }
                            ?: "Cut for a buck — Round ${activeCut.round} in progress!"
                        CutStage.REVEAL -> "Cut for a buck — Round ${activeCut.round} reveal"
                        CutStage.WINNER -> activeCut.winner?.let { "Cut for a buck winner: $it" } ?: "Cut for a buck complete"
                    }
                    Surface(
                        color = BabPalette.Warning.copy(alpha = 0.18f),
                        shape = RoundedCornerShape(BabRadius.sm),
                        border = BorderStroke(1.dp, BabPalette.Warning),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                            modifier = Modifier.padding(horizontal = 10.dp, vertical = 7.dp),
                        ) {
                            Text(
                                text = statusLine,
                                color = BabPalette.Warning,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.Bold,
                                textAlign = TextAlign.Center,
                            )
                            if (cutInProgress && isCutParticipant) {
                                Text(
                                    text = "If you don't join, the server draws for you.",
                                    color = BabPalette.TextSecondary,
                                    fontSize = 11.sp,
                                    textAlign = TextAlign.Center,
                                )
                            }
                        }
                    }
                }
                Button(
                    onClick = onReturn,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (isTournament) BabPalette.Warning else BabPalette.Primary,
                        contentColor = if (isTournament) BabPalette.TextOnLight else BabPalette.TextOnPrimary,
                    ),
                    shape = RoundedCornerShape(BabRadius.md),
                    modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                ) {
                    Text(
                        text = when {
                            isTournament && cutInProgress && isCutParticipant -> "Join Cut for a buck"
                            isTournament && cutInProgress -> "Watch Cut for a buck"
                            isTournament -> "Return to Tournament"
                            hasPlayAgainLobby -> "Return to Lobby"
                            else -> "Return to Lobby"
                        },
                        fontWeight = FontWeight.Bold,
                        fontSize = 16.sp,
                    )
                }
            }
        }
    }
}

@Composable
private fun EndScoreColumn(
    name1: String,
    name2: String,
    score: Int,
    nameColor: androidx.compose.ui.graphics.Color,
    scoreColor: androidx.compose.ui.graphics.Color,
    modifier: Modifier = Modifier,
) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(2.dp),
        modifier = modifier,
    ) {
        Text(name1, color = nameColor, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(name2, color = nameColor, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Spacer(Modifier.height(4.dp))
        Text("$score", color = scoreColor, fontSize = 30.sp, fontWeight = FontWeight.ExtraBold)
    }
}
