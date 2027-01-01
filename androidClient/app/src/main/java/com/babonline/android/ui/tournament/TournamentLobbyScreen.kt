package com.babonline.android.ui.tournament

import android.os.SystemClock
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.EmojiEvents
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material.icons.filled.StopCircle
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.babonline.android.model.*
import com.babonline.android.store.CutOrder
import com.babonline.android.store.TournamentLobbySlot
import com.babonline.android.store.TournamentRename
import com.babonline.android.store.VoiceUiState
import com.babonline.android.table.CardBackView
import com.babonline.android.table.PlayingCardView
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import com.babonline.android.ui.components.BabAvatar
import com.babonline.android.ui.components.ChatPanel
import com.babonline.android.ui.game.VoiceMuteButton
import kotlinx.coroutines.delay
import kotlin.math.PI
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TournamentLobbyScreen(
    tournament: TournamentState,
    myUsername: String?,
    canSendActions: Boolean,
    blockedUsers: Set<String>,
    voice: VoiceUiState,
    onLeave: () -> Unit,
    onCancelTournament: () -> Unit,
    onToggleReady: (Boolean) -> Unit,
    onSetRounds: (Int) -> Unit,
    onRename: (String) -> Unit = {},
    onBegin: () -> Unit,
    onBeginNextRound: () -> Unit,
    onJoinTournament: () -> Unit = {},
    onSpectateGame: (String) -> Unit,
    onCutDraw: (Int, Int?) -> Unit,
    onSendChat: (String) -> Unit,
    onToggleVoiceMute: () -> Unit,
    onOpenVoicePanel: () -> Unit,
    onInspectUser: (String) -> Unit,
    onReportUser: (String, String?) -> Unit,
    onBlockUser: (String) -> Unit,
    nowElapsedMs: () -> Long = { SystemClock.elapsedRealtime() },
) {
    var draft by remember { mutableStateOf("") }
    var confirmLeaveOpen by remember { mutableStateOf(false) }
    var confirmEndOpen by remember { mutableStateOf(false) }
    var renameOpen by remember(tournament.tournamentId) { mutableStateOf(false) }
    var lastLateJoinTapMs by remember(tournament.tournamentId) { mutableStateOf<Long?>(null) }

    val actionsEnabled = canSendActions && tournament.rejoiningTournamentId == null
    val amHost = tournament.isHost(myUsername)
    val amReady = tournament.myReady(myUsername)
    // the host, before the tournament begins (the server's rule); the dialog goes with the choice
    val canRename = tournament.phase == "lobby" && amHost && !tournament.isSpectator
    LaunchedEffect(canRename) { if (!canRename) renameOpen = false }
    val slot = TournamentLobbySlot.compute(tournament, myUsername)
    val onLateJoinTap: () -> Unit = {
        val now = nowElapsedMs()
        val prev = lastLateJoinTapMs
        if (prev == null || (now - prev) >= TournamentLobbySlot.JOIN_DEBOUNCE_MS) {
            lastLateJoinTapMs = now
            onJoinTournament()
        }
    }

    BackHandler {
        if (tournament.phase == "complete") onLeave() else confirmLeaveOpen = true
    }

    val subtitle = when (tournament.phase) {
        "lobby" -> "Waiting to start · ${tournament.totalRounds} ${if (tournament.totalRounds == 1) "round" else "rounds"}"
        "round_active" -> "Round ${tournament.currentRound} of ${tournament.totalRounds}"
        "between_rounds" -> "Round ${tournament.currentRound} of ${tournament.totalRounds} complete"
        "cut" -> "Cut for a buck"
        "complete" -> "Tournament complete"
        else -> tournament.phase
    }

    Scaffold(
        containerColor = BabPalette.Surface0,
        contentWindowInsets = WindowInsets.safeDrawing,
        topBar = {
            TopAppBar(
                windowInsets = WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Top),
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = BabPalette.Surface1,
                    titleContentColor = BabPalette.TextPrimary,
                ),
                navigationIcon = {
                    IconButton(onClick = { if (tournament.phase == "complete") onLeave() else confirmLeaveOpen = true }) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Leave Tournament", tint = BabPalette.TextPrimary)
                    }
                },
                title = {
                    Column {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Icon(Icons.Default.EmojiEvents, null, tint = BabPalette.Warning, modifier = Modifier.size(18.dp))
                            Text(
                                text = tournament.name.ifEmpty { "Tournament" },
                                color = BabPalette.Warning,
                                fontSize = 16.sp,
                                fontWeight = FontWeight.Bold,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f, fill = false).testTag("tournament.title"),
                            )
                            if (canRename) {
                                // a full-size target around a small glyph
                                IconButton(
                                    enabled = actionsEnabled,
                                    onClick = { renameOpen = true },
                                    modifier = Modifier.size(width = 40.dp, height = 28.dp).testTag("tournament.rename"),
                                ) {
                                    Icon(
                                        Icons.Default.Edit,
                                        contentDescription = TournamentRename.TITLE,
                                        tint = BabPalette.TextSecondary,
                                        modifier = Modifier.size(18.dp),
                                    )
                                }
                            }
                        }
                        Text(subtitle, color = BabPalette.TextSecondary, fontSize = 12.sp)
                        val voiceBanner = voice.voiceFullNotice ?: voice.tournamentSfuNotice
                        if (voiceBanner != null) {
                            Text(voiceBanner, color = BabPalette.Warning, fontSize = 11.sp, maxLines = 2)
                        }
                    }
                },
                actions = {
                    if (voice.isActive && !tournament.isSpectator) {
                        VoiceMuteButton(
                            voice = voice,
                            onToggleMute = onToggleVoiceMute,
                            onLongPressOpenPanel = onOpenVoicePanel,
                            modifier = Modifier.padding(end = 6.dp),
                        )
                    }
                    if (amHost && tournament.phase != "cut" && tournament.phase != "complete") {
                        IconButton(enabled = actionsEnabled, onClick = { confirmEndOpen = true }) {
                            Icon(Icons.Default.StopCircle, contentDescription = "End Tournament", tint = BabPalette.DangerText)
                        }
                    }
                },
            )
        },
    ) { padding ->
        BoxWithConstraints(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding),
        ) {
            val isWide = maxWidth >= 600.dp
            val imeVisible = WindowInsets.ime.getBottom(androidx.compose.ui.platform.LocalDensity.current) > 0
            val showActionBar = slot != null
            val mainContent: @Composable (Modifier, Boolean) -> Unit = { mod, includeActionBar ->
                Column(modifier = mod) {
                    LazyColumn(
                        contentPadding = PaddingValues(12.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier.weight(1f).fillMaxWidth(),
                    ) {
                        // Phase-specific hero section
                        when (tournament.phase) {
                            "cut" -> item {
                                CutForABuckStage(
                                    cut = tournament.cut,
                                    myUsername = myUsername,
                                    isSpectator = tournament.isSpectator,
                                    onDraw = onCutDraw,
                                    onInspectUser = onInspectUser,
                                )
                            }
                            "complete" -> item {
                                TournamentFinalCard(
                                    tournament = tournament,
                                    onReturnToMainRoom = onLeave,
                                )
                            }
                            else -> {
                                if (tournament.phase == "lobby" && amHost) {
                                    item {
                                        TournamentRoundsPicker(
                                            selectedRounds = tournament.totalRounds,
                                            enabled = actionsEnabled,
                                            onSelect = onSetRounds,
                                        )
                                    }
                                }
                                item {
                                    TournamentPlayerListCard(
                                        tournament = tournament,
                                        myUsername = myUsername,
                                        actionsEnabled = actionsEnabled,
                                        onToggleMyReady = { onToggleReady(!amReady) },
                                        onInspectUser = onInspectUser,
                                    )
                                }
                            }
                        }

                        val watchableGames = tournament.activeGames.filter { it.status == "active" }
                        if (watchableGames.isNotEmpty() && tournament.phase == "round_active") {
                            item {
                                TournamentActiveGamesCard(
                                    games = watchableGames,
                                    onSpectate = onSpectateGame,
                                )
                            }
                        }

                        if (tournament.pairings.isNotEmpty()) {
                            item {
                                TournamentPairingsCard(
                                    pairings = tournament.pairings,
                                    myUsername = myUsername,
                                    isSpectator = tournament.isSpectator,
                                )
                            }
                        }

                        if (tournament.scoreboard.isNotEmpty() && tournament.phase != "complete") {
                            item {
                                TournamentScoreboardCard(
                                    scoreboard = tournament.scoreboard,
                                    totalRounds = tournament.totalRounds,
                                )
                            }
                        }
                    }

                    if (includeActionBar && slot != null) {
                        TournamentBottomActionBar(
                            slot = slot,
                            enabled = actionsEnabled,
                            onToggleReady = { onToggleReady(!amReady) },
                            onBegin = if (tournament.phase == "lobby") onBegin else onBeginNextRound,
                            onJoinLate = onLateJoinTap,
                        )
                    }
                }
            }

            if (isWide) {
                Row(modifier = Modifier.fillMaxSize()) {
                    mainContent(Modifier.weight(0.58f).fillMaxHeight(), true)
                    VerticalDivider(color = BabPalette.LineSubtle)
                    ChatPanel(
                        title = "Tournament Chat",
                        messages = tournament.messages,
                        blockedUsers = blockedUsers,
                        myUsername = myUsername,
                        draft = draft,
                        onDraftChange = { draft = it },
                        onSend = onSendChat,
                        sendEnabled = actionsEnabled,
                        onInspectUser = onInspectUser,
                        onReportUser = onReportUser,
                        onBlockUser = onBlockUser,
                        modifier = Modifier.weight(0.42f).fillMaxHeight(),
                    )
                }
            } else {
                // D11 & r5-sheets-5: Ready / Begin button is UNDER chat; hide while keyboard is open so chat isn't squeezed
                Column(modifier = Modifier.fillMaxSize()) {
                    mainContent(Modifier.weight(if (imeVisible) 0.36f else 0.56f).fillMaxWidth(), false)
                    HorizontalDivider(color = BabPalette.LineStrong)
                    ChatPanel(
                        title = "Chat",
                        messages = tournament.messages,
                        blockedUsers = blockedUsers,
                        myUsername = myUsername,
                        draft = draft,
                        onDraftChange = { draft = it },
                        onSend = onSendChat,
                        sendEnabled = actionsEnabled,
                        onInspectUser = onInspectUser,
                        onReportUser = onReportUser,
                        onBlockUser = onBlockUser,
                        modifier = Modifier.weight(if (imeVisible) 0.64f else 0.44f).fillMaxWidth(),
                    )
                    if (slot != null && !imeVisible) {
                        TournamentBottomActionBar(
                            slot = slot,
                            enabled = actionsEnabled,
                            onToggleReady = { onToggleReady(!amReady) },
                            onBegin = if (tournament.phase == "lobby") onBegin else onBeginNextRound,
                            onJoinLate = onLateJoinTap,
                        )
                    }
                }
            }
        }
    }

    if (confirmLeaveOpen) {
        val msg = TournamentLobbySlot.leaveConfirmMessage(tournament, myUsername)
        AlertDialog(
            onDismissRequest = { confirmLeaveOpen = false },
            containerColor = BabPalette.Surface1,
            title = { Text(if (tournament.isSpectator) "Stop watching?" else "Leave tournament?", color = BabPalette.TextPrimary) },
            text = { Text(msg, color = BabPalette.TextSecondary) },
            confirmButton = {
                Button(
                    onClick = { confirmLeaveOpen = false; onLeave() },
                    colors = ButtonDefaults.buttonColors(containerColor = BabPalette.DangerSolid, contentColor = BabPalette.TextPrimary),
                ) { Text(if (tournament.isSpectator) "Stop Watching" else "Leave Tournament", fontWeight = FontWeight.Bold) }
            },
            dismissButton = {
                TextButton(onClick = { confirmLeaveOpen = false }) {
                    Text(if (tournament.isSpectator) "Keep Watching" else "Stay", color = BabPalette.TextSecondary)
                }
            },
        )
    }

    if (renameOpen && canRename) {
        TournamentRenameDialog(
            current = tournament.name,
            enabled = actionsEnabled,
            onSave = { renameOpen = false; onRename(it) },
            onDismiss = { renameOpen = false },
        )
    }

    if (confirmEndOpen) {
        val endMsg = if (tournament.phase == "lobby") {
            "The tournament ends for everyone before it starts."
        } else {
            "The tournament ends for everyone, and any games still in play stop now."
        }
        AlertDialog(
            onDismissRequest = { confirmEndOpen = false },
            containerColor = BabPalette.Surface1,
            title = { Text("End tournament?", color = BabPalette.TextPrimary) },
            text = { Text(endMsg, color = BabPalette.TextSecondary) },
            confirmButton = {
                Button(
                    enabled = actionsEnabled,
                    onClick = { confirmEndOpen = false; onCancelTournament() },
                    colors = ButtonDefaults.buttonColors(containerColor = BabPalette.DangerSolid, contentColor = BabPalette.TextPrimary),
                ) { Text("End Tournament", fontWeight = FontWeight.Bold) }
            },
            dismissButton = {
                TextButton(onClick = { confirmEndOpen = false }) { Text("Keep Tournament", color = BabPalette.TextSecondary) }
            },
        )
    }
}

/** The host's rename: the name in one field, selected, so typing replaces it. The keyboard's Done saves. */
@Composable
private fun TournamentRenameDialog(
    current: String,
    enabled: Boolean,
    onSave: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    var field by remember { mutableStateOf(TextFieldValue(current, TextRange(0, current.length))) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    val name = TournamentRename.trimmed(field.text)
    val canSave = enabled && name.isNotEmpty()
    val save = { if (canSave) TournamentRename.toSend(field.text, current)?.let(onSave) ?: onDismiss() }
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = BabPalette.Surface1,
        title = { Text(TournamentRename.TITLE, color = BabPalette.TextPrimary) },
        text = {
            OutlinedTextField(
                value = field,
                onValueChange = {
                    field = if (it.text.length <= TournamentRename.MAX_LENGTH) it else it.copy(text = TournamentRename.clipped(it.text))
                },
                label = { Text("Name") },
                singleLine = true,
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { save() }),
                modifier = Modifier.fillMaxWidth().focusRequester(focus).testTag("tournament.rename.field"),
            )
        },
        confirmButton = {
            Button(enabled = canSave, onClick = { save() }, modifier = Modifier.testTag("tournament.rename.save")) {
                Text("Save", fontWeight = FontWeight.Bold)
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("Cancel", color = BabPalette.TextSecondary) }
        },
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TournamentRoundsPicker(
    selectedRounds: Int,
    enabled: Boolean,
    onSelect: (Int) -> Unit,
) {
    Surface(
        color = BabPalette.Surface1,
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, BabPalette.LineSubtle),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Rounds", color = BabPalette.TextSecondary, fontSize = 12.sp, fontWeight = FontWeight.Bold)
            SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                (1..5).forEachIndexed { idx, count ->
                    SegmentedButton(
                        enabled = enabled,
                        selected = selectedRounds == count,
                        onClick = { onSelect(count) },
                        shape = SegmentedButtonDefaults.itemShape(idx, 5),
                    ) { Text("$count") }
                }
            }
        }
    }
}

@Composable
private fun TournamentPlayerListCard(
    tournament: TournamentState,
    myUsername: String?,
    actionsEnabled: Boolean,
    onToggleMyReady: () -> Unit,
    onInspectUser: (String) -> Unit,
) {
    Surface(
        color = BabPalette.Surface1,
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, BabPalette.LineSubtle),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                "Players (${tournament.players.size})",
                color = BabPalette.TextSecondary,
                fontSize = 12.sp,
                fontWeight = FontWeight.Bold,
            )
            tournament.players.forEach { p ->
                val isSelf = myUsername != null && p.username.equals(myUsername, ignoreCase = true)
                val isSittingOut = tournament.readyDeadlinePassed && p.connected && !p.ready && !p.isCreator
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .alpha(if (p.connected) 1f else 0.5f)
                        .clickable { onInspectUser(p.username) }
                        .padding(vertical = 3.dp),
                ) {
                    BabAvatar(username = p.username, stockPic = p.stockPic, size = 34.dp)
                    Column(modifier = Modifier.weight(1f)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(
                                text = if (isSelf) "${p.username} (you)" else p.username,
                                color = BabPalette.TextPrimary,
                                fontSize = 14.sp,
                                fontWeight = if (isSelf) FontWeight.Bold else FontWeight.Medium,
                            )
                            if (p.isCreator) {
                                Surface(color = BabPalette.Warning.copy(alpha = 0.2f), shape = RoundedCornerShape(4.dp)) {
                                    Text("HOST", color = BabPalette.Warning, fontSize = 10.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(horizontal = 5.dp, vertical = 1.dp))
                                }
                            }
                        }
                        if (!p.connected) {
                            Text("reconnecting…", color = BabPalette.Warning, fontSize = 11.sp, fontStyle = FontStyle.Italic)
                        } else if (isSittingOut) {
                            Text("Sitting out", color = BabPalette.TextDim, fontSize = 11.sp, fontStyle = FontStyle.Italic)
                        }
                    }

                    if (tournament.phase == "lobby" || tournament.phase == "between_rounds") {
                        if (isSelf && !tournament.isSpectator) {
                            IconButton(
                                enabled = actionsEnabled,
                                onClick = onToggleMyReady,
                                modifier = Modifier.size(40.dp),
                            ) {
                                Icon(
                                    imageVector = if (p.ready) Icons.Default.CheckCircle else Icons.Default.RadioButtonUnchecked,
                                    contentDescription = if (p.ready) "Ready (tap to unready)" else "Not ready (tap to ready)",
                                    tint = if (p.ready) BabPalette.Success else BabPalette.TextDim,
                                )
                            }
                        } else {
                            Icon(
                                imageVector = if (p.ready) Icons.Default.CheckCircle else Icons.Default.RadioButtonUnchecked,
                                contentDescription = null,
                                tint = if (p.ready) BabPalette.Success else BabPalette.TextDim,
                                modifier = Modifier.size(22.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun TournamentBottomActionBar(
    slot: TournamentLobbySlot.Slot,
    enabled: Boolean,
    onToggleReady: () -> Unit,
    onBegin: () -> Unit,
    onJoinLate: () -> Unit,
) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp),
        modifier = Modifier
            .fillMaxWidth()
            .background(BabPalette.Surface1)
            .padding(12.dp),
    ) {
        if (slot.caption != null) {
            Text(
                text = slot.caption,
                color = BabPalette.TextSecondary,
                fontSize = 12.sp,
                textAlign = TextAlign.Center,
                modifier = Modifier.testTag("tournament.actionCaption"),
            )
        }
        when (slot.action) {
            TournamentLobbySlot.Action.BEGIN -> {
                Button(
                    enabled = enabled,
                    onClick = onBegin,
                    colors = ButtonDefaults.buttonColors(containerColor = BabPalette.Warning, contentColor = BabPalette.TextOnLight),
                    shape = RoundedCornerShape(BabRadius.md),
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 48.dp)
                        .testTag("tournament.actionButton"),
                ) {
                    Text(slot.label, fontWeight = FontWeight.Bold, fontSize = 16.sp)
                }
            }
            TournamentLobbySlot.Action.READY, TournamentLobbySlot.Action.UNREADY -> {
                val amReady = slot.action == TournamentLobbySlot.Action.UNREADY
                Button(
                    enabled = enabled,
                    onClick = onToggleReady,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (amReady) BabPalette.Surface2 else BabPalette.Primary,
                        contentColor = if (amReady) BabPalette.TextPrimary else BabPalette.TextOnPrimary,
                    ),
                    border = if (amReady) BorderStroke(1.dp, BabPalette.LineStrong) else null,
                    shape = RoundedCornerShape(BabRadius.md),
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 48.dp)
                        .testTag("tournament.actionButton"),
                ) {
                    Text(slot.label, fontWeight = FontWeight.Bold, fontSize = 16.sp)
                }
            }
            TournamentLobbySlot.Action.JOIN, TournamentLobbySlot.Action.SEAT -> {
                Button(
                    enabled = enabled,
                    onClick = onJoinLate,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = BabPalette.Primary,
                        contentColor = BabPalette.TextOnPrimary,
                    ),
                    shape = RoundedCornerShape(BabRadius.md),
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 48.dp)
                        .testTag("tournament.actionButton"),
                ) {
                    Text(slot.label, fontWeight = FontWeight.Bold, fontSize = 16.sp)
                }
            }
        }
    }
}

@Composable
private fun TournamentActiveGamesCard(
    games: List<TournamentActiveGame>,
    onSpectate: (String) -> Unit,
) {
    Surface(
        color = BabPalette.Surface1,
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, BabPalette.LineSubtle),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Tables in Progress", color = BabPalette.TextSecondary, fontSize = 12.sp, fontWeight = FontWeight.Bold)
            games.forEach { g ->
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                    val botsSuffix = if (g.botCount > 0) " + ${g.botCount} ${if (g.botCount == 1) "bot" else "bots"}" else ""
                    Text(
                        text = g.humanPlayers.joinToString(", ") + botsSuffix,
                        color = BabPalette.TextPrimary,
                        fontSize = 13.sp,
                        modifier = Modifier.weight(1f),
                    )
                    OutlinedButton(
                        onClick = { onSpectate(g.gameId) },
                        contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp),
                    ) { Text("Watch", fontSize = 12.sp, color = BabPalette.TextPrimary) }
                }
            }
        }
    }
}

private fun teamContains(team: List<String?>, me: String?): Boolean =
    !me.isNullOrEmpty() && team.any { it.equals(me, ignoreCase = true) }

private fun formatPairingTeam(team: List<String?>, me: String?): String {
    if (teamContains(team, me)) {
        val other = if (team.getOrNull(0).equals(me, ignoreCase = true)) team.getOrNull(1) else team.getOrNull(0)
        return "You & ${other ?: "a bot"}"
    }
    if (team.all { it == null }) return "two bots"
    return team.joinToString(" & ") { it ?: "a bot" }
}

private fun formatPairingLine(teams: List<List<String?>>, me: String?): String {
    val myIdx = teams.indexOfFirst { teamContains(it, me) }
    val ordered = if (myIdx > 0) listOf(teams[myIdx]) + teams.filterIndexed { i, _ -> i != myIdx } else teams
    return ordered.joinToString(" vs ") { formatPairingTeam(it, me) }
}

@Composable
private fun TournamentPairingsCard(
    pairings: List<TournamentRoundPairings>,
    myUsername: String?,
    isSpectator: Boolean,
) {
    val hasAny = pairings.any { r -> r.tables.any { t -> t.teams.flatten().filterNotNull().size >= 2 } }
    if (!hasAny) return

    Surface(
        color = BabPalette.Surface1,
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, BabPalette.LineSubtle),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (isSpectator) {
                // Spectators see every round, newest first.
                pairings.sortedByDescending { it.roundNumber }.filter { it.tables.isNotEmpty() }.forEach { round ->
                    Text("Round ${round.roundNumber} pairings", color = BabPalette.TextSecondary, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                    round.tables.forEach { table ->
                        Surface(
                            color = BabPalette.Surface2,
                            shape = RoundedCornerShape(BabRadius.sm),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Text(
                                text = formatPairingLine(table.teams, me = null),
                                color = BabPalette.TextPrimary,
                                fontSize = 13.sp,
                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 7.dp),
                            )
                        }
                    }
                }
            } else {
                // Members see latest round with their table first ("You & ..."), plus "Partners so far".
                val latest = pairings.maxByOrNull { it.roundNumber }
                if (latest != null && latest.tables.isNotEmpty()) {
                    val myTable = latest.tables.firstOrNull { t -> t.teams.any { teamContains(it, myUsername) } }
                    val orderedTables = if (myTable != null) {
                        listOf(myTable) + latest.tables.filterNot { it == myTable }
                    } else {
                        latest.tables
                    }
                    Text("Round ${latest.roundNumber} pairings", color = BabPalette.TextSecondary, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                    orderedTables.forEachIndexed { idx, table ->
                        val isMine = myTable != null && idx == 0
                        Surface(
                            color = if (isMine) BabPalette.Primary.copy(alpha = 0.12f) else BabPalette.Surface2,
                            shape = RoundedCornerShape(BabRadius.sm),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Text(
                                text = formatPairingLine(table.teams, me = myUsername),
                                color = if (isMine) BabPalette.Primary else BabPalette.TextPrimary,
                                fontSize = 13.sp,
                                fontWeight = if (isMine) FontWeight.SemiBold else FontWeight.Normal,
                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 7.dp),
                            )
                        }
                    }
                }
                if (!myUsername.isNullOrEmpty()) {
                    Text(
                        "Partners so far",
                        color = BabPalette.TextSecondary,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier.padding(top = 4.dp),
                    )
                    pairings.sortedBy { it.roundNumber }.forEach { round ->
                        val myTeam = round.tables.flatMap { it.teams }.firstOrNull { teamContains(it, myUsername) }
                        val partner = if (myTeam == null) {
                            "sat out"
                        } else {
                            val other = if (myTeam.getOrNull(0).equals(myUsername, ignoreCase = true)) myTeam.getOrNull(1) else myTeam.getOrNull(0)
                            other ?: "a bot"
                        }
                        Text(
                            text = "Round ${round.roundNumber} · $partner",
                            color = if (partner == "sat out") BabPalette.TextDim else BabPalette.TextPrimary,
                            fontSize = 12.sp,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun TournamentScoreboardCard(
    scoreboard: List<TournamentScoreEntry>,
    totalRounds: Int,
) {
    val flagsUsed = scoreboard.flatMap { it.roundFlags }.filterNotNull().toSet()
    Surface(
        color = BabPalette.Surface1,
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, BabPalette.LineSubtle),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Standings", color = BabPalette.TextSecondary, fontSize = 12.sp, fontWeight = FontWeight.Bold)
            Column(modifier = Modifier.horizontalScroll(rememberScrollState())) {
                Row(modifier = Modifier.padding(vertical = 4.dp)) {
                    Text("#", color = BabPalette.TextDim, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.width(22.dp))
                    Text("Player", color = BabPalette.TextDim, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.width(92.dp))
                    for (r in 1..totalRounds) {
                        Text("R$r", color = BabPalette.TextDim, fontSize = 11.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.End, modifier = Modifier.width(38.dp))
                    }
                    Text("Total", color = BabPalette.Gold, fontSize = 11.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.End, modifier = Modifier.width(48.dp))
                }
                HorizontalDivider(color = BabPalette.LineSubtle)
                scoreboard.sortedByDescending { it.totalScore }.forEachIndexed { idx, row ->
                    val rankColor = when (idx) {
                        0 -> BabPalette.Gold
                        1 -> BabPalette.MedalSilver
                        2 -> BabPalette.MedalBronze
                        else -> BabPalette.TextDim
                    }
                    Row(modifier = Modifier.padding(vertical = 5.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text("${idx + 1}", color = rankColor, fontSize = 12.sp, fontWeight = FontWeight.Bold, modifier = Modifier.width(22.dp))
                        Text(row.username, color = BabPalette.TextPrimary, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.width(92.dp))
                        for (r in 0 until totalRounds) {
                            val sc = row.roundScores.getOrNull(r)
                            val flag = when (row.roundFlags.getOrNull(r)) {
                                "aborted" -> "*"
                                "left" -> "†"
                                "missed" -> "‡"
                                else -> ""
                            }
                            Text(
                                text = if (sc != null) "$sc$flag" else "—",
                                color = BabPalette.TextSecondary,
                                fontSize = 12.sp,
                                textAlign = TextAlign.End,
                                modifier = Modifier.width(38.dp),
                            )
                        }
                        Text("${row.totalScore}", color = BabPalette.TextPrimary, fontSize = 13.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.End, modifier = Modifier.width(48.dp))
                    }
                }
            }
            if (flagsUsed.isNotEmpty()) {
                val legend = buildList {
                    if ("aborted" in flagsUsed) add("* table ended early")
                    if ("left" in flagsUsed) add("† left the table")
                    if ("missed" in flagsUsed) add("‡ sat out")
                }.joinToString("   ")
                Text(legend, color = BabPalette.TextDim, fontSize = 11.sp)
            }
        }
    }
}

@Composable
private fun TournamentFinalCard(
    tournament: TournamentState,
    onReturnToMainRoom: () -> Unit,
) {
    Surface(
        color = BabPalette.Surface1,
        shape = RoundedCornerShape(BabRadius.lg),
        border = BorderStroke(1.dp, BabPalette.Gold.copy(alpha = 0.6f)),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier.padding(16.dp),
        ) {
            Icon(Icons.Default.EmojiEvents, null, tint = BabPalette.Gold, modifier = Modifier.size(40.dp))
            val winnerNames = tournament.winners.ifEmpty {
                val top = tournament.scoreboard.maxOfOrNull { it.totalScore }
                tournament.scoreboard.filter { it.totalScore == top }.map { it.username }
            }
            Text(
                text = if (winnerNames.size == 1) "${winnerNames.first()} wins!" else "Winners: ${winnerNames.joinToString(", ")}",
                color = BabPalette.Gold,
                fontSize = 22.sp,
                fontWeight = FontWeight.ExtraBold,
                textAlign = TextAlign.Center,
            )
            tournament.cutResult?.let { cut ->
                Surface(color = BabPalette.Success.copy(alpha = 0.14f), shape = RoundedCornerShape(BabRadius.pill)) {
                    Text(
                        "Cut for a buck winner: ${cut.winner}",
                        color = BabPalette.Success,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 4.dp),
                    )
                }
            }
            TournamentScoreboardCard(scoreboard = tournament.scoreboard, totalRounds = tournament.totalRounds)
            Button(
                onClick = onReturnToMainRoom,
                colors = ButtonDefaults.buttonColors(containerColor = BabPalette.Warning, contentColor = BabPalette.TextOnLight),
                shape = RoundedCornerShape(BabRadius.md),
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
            ) {
                Text("Return to Main Room", fontWeight = FontWeight.Bold)
            }
            Text("This lobby stays open while people are here, for up to 2 hours", color = BabPalette.TextDim, fontSize = 11.sp)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun CutForABuckStage(
    cut: CutForABuckState,
    myUsername: String?,
    isSpectator: Boolean,
    onDraw: (Int, Int?) -> Unit,
    onInspectUser: (String) -> Unit,
) {
    var modeIdx by remember { mutableIntStateOf(0) } // 0 = Ring, 1 = List
    var pickerOpen by remember(cut.round, cut.stage) { mutableStateOf(false) }
    var selectedSlot by remember(cut.round, cut.stage) { mutableStateOf<Int?>(null) }

    val canDraw = cut.canDraw(myUsername, isSpectator)
    val canSayBack = cut.canSayBack(myUsername, isSpectator)
    val ringPlayers = cut.ringPlayers
    val cutMe = if (isSpectator) null else myUsername
    val revealKey = if (cut.revealedDraws.isNotEmpty()) cut.lastRevealRound ?: cut.round else null
    var verdictPending by remember(revealKey) { mutableStateOf(revealKey != null) }
    LaunchedEffect(revealKey) {
        if (revealKey != null) {
            delay(1_200L)
            verdictPending = false
        }
    }
    val targetClock = if (cut.stage == CutStage.GATHER) cut.startsAtElapsedMs else cut.closesAtElapsedMs

    var secLeft by remember(targetClock) { mutableStateOf<Int?>(null) }
    LaunchedEffect(targetClock) {
        val target = targetClock ?: run { secLeft = null; return@LaunchedEffect }
        while (true) {
            val rem = ceil((target - SystemClock.elapsedRealtime()) / 1000.0).toInt().coerceAtLeast(0)
            secLeft = rem
            if (rem <= 0) break
            delay(250L)
        }
    }

    Surface(
        color = BabPalette.FeltDeep,
        shape = RoundedCornerShape(BabRadius.lg),
        border = BorderStroke(1.dp, BabPalette.Gold.copy(alpha = 0.65f)),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(10.dp),
            modifier = Modifier.padding(14.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.weight(1f)) {
                    Text("$ Cut for a buck", color = BabPalette.Gold, fontSize = 18.sp, fontWeight = FontWeight.ExtraBold)
                    val roundLine = when {
                        cut.winner != null -> "${cut.winner} won cut for a buck!"
                        cut.stage == CutStage.GATHER -> "Gathering players" + (secLeft?.let { " · ${it}s" } ?: "…")
                        cut.stage == CutStage.REVEAL -> {
                            val base = if (cut.redraw) "Round ${cut.round} · All tied — redraw!" else "Round ${cut.round} · Turning cards"
                            base + (secLeft?.let { " · ${it}s" } ?: "")
                        }
                        cut.round > 0 -> "Round ${cut.round} · ${cut.alive.size} alive" + (secLeft?.let { " · ${it}s" } ?: "")
                        else -> "Starting soon…"
                    }
                    Text(roundLine, color = BabPalette.TextSecondary, fontSize = 12.sp)
                    Text(
                        "${cut.deckLeft} cards left in deck" + if (cut.reshuffled) " · Shuffled" else "",
                        color = BabPalette.TextDim,
                        fontSize = 11.sp,
                    )
                }
                SingleChoiceSegmentedButtonRow {
                    SegmentedButton(
                        selected = modeIdx == 0,
                        onClick = { modeIdx = 0 },
                        shape = SegmentedButtonDefaults.itemShape(0, 2),
                    ) { Text("Ring", fontSize = 12.sp) }
                    SegmentedButton(
                        selected = modeIdx == 1,
                        onClick = { modeIdx = 1 },
                        shape = SegmentedButtonDefaults.itemShape(1, 2),
                    ) { Text("List", fontSize = 12.sp) }
                }
            }

            if (modeIdx == 0 && ringPlayers.size in 2..12) {
                // Ring stage with self at 6 o'clock and center interactive deck
                BoxWithConstraints(
                    modifier = Modifier.fillMaxWidth().height(300.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    val cx = maxWidth.value / 2f
                    val cy = maxHeight.value / 2f
                    val radius = min(cx, cy) - 46f

                    val ordered = remember(ringPlayers, cutMe) {
                        CutOrder.ring(ringPlayers, cutMe)
                    }

                    ordered.forEachIndexed { idx, user ->
                        val angle = PI / 2.0 + (2.0 * PI * idx / ordered.size)
                        val px = cx + (radius * cos(angle)).toFloat()
                        val py = cy + (radius * sin(angle)).toFloat()
                        val isAlive = cut.stage == CutStage.GATHER || cut.alive.any { it.equals(user, ignoreCase = true) }
                        val reveal = cut.revealedDraws.firstOrNull { it.username.equals(user, ignoreCase = true) }
                        val priorCards = cut.historyByUser[user].orEmpty()
                        val drew = cut.drawnSlotsByUser.keys.any { it.equals(user, ignoreCase = true) }
                        val isOutNow = cut.eliminatedThisRound.any { it.equals(user, ignoreCase = true) }
                        val isWinner = cut.winner.equals(user, ignoreCase = true)

                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            modifier = Modifier
                                .offset(x = (px - cx).dp, y = (py - cy).dp)
                                .alpha(if (isAlive || isWinner || reveal != null) 1f else 0.45f)
                                .clickable { onInspectUser(user) },
                        ) {
                            when {
                                reveal != null -> {
                                    Box {
                                        if (priorCards.size > 1) {
                                            PlayingCardView(
                                                card = priorCards[priorCards.lastIndex - 1],
                                                cornerRadius = 4.dp,
                                                modifier = Modifier
                                                    .offset(x = (-6).dp, y = (-4).dp)
                                                    .size(34.dp, 48.dp)
                                                    .alpha(0.65f),
                                            )
                                        }
                                        PlayingCardView(
                                            card = reveal.card,
                                            cornerRadius = 4.dp,
                                            modifier = Modifier
                                                .size(38.dp, 54.dp)
                                                .then(if (isOutNow) Modifier.border(2.dp, BabPalette.DangerSolid, RoundedCornerShape(4.dp)) else Modifier),
                                        )
                                    }
                                }
                                drew -> CardBackView(CardBackColor.RED, cornerRadius = 4.dp, modifier = Modifier.size(34.dp, 48.dp))
                                priorCards.isNotEmpty() -> PlayingCardView(
                                    card = priorCards.last(),
                                    cornerRadius = 4.dp,
                                    modifier = Modifier.size(34.dp, 48.dp).alpha(0.75f),
                                )
                                else -> BabAvatar(
                                    username = user,
                                    size = 38.dp,
                                    ringColor = when {
                                        isWinner -> BabPalette.Gold
                                        isAlive -> BabPalette.Gold.copy(alpha = 0.65f)
                                        else -> BabPalette.LineSubtle
                                    },
                                )
                            }
                            Text(
                                text = user,
                                color = if (isWinner) BabPalette.Gold else BabPalette.TextPrimary,
                                fontSize = 11.sp,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.widthIn(max = 72.dp),
                            )
                        }
                    }

                    // Center deck or winner trophy
                    if (cut.winner != null) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            Icon(Icons.Default.EmojiEvents, null, tint = BabPalette.Gold, modifier = Modifier.size(44.dp))
                            Text(cut.winner, color = BabPalette.Gold, fontWeight = FontWeight.ExtraBold, fontSize = 16.sp)
                        }
                    } else {
                        Box(
                            contentAlignment = Alignment.Center,
                            modifier = Modifier
                                .size(64.dp, 92.dp)
                                .clickable(enabled = canDraw) { pickerOpen = !pickerOpen },
                        ) {
                            CardBackView(CardBackColor.RED, modifier = Modifier.fillMaxSize())
                            if (canDraw) {
                                Surface(color = BabPalette.Surface0.copy(alpha = 0.85f), shape = RoundedCornerShape(BabRadius.pill)) {
                                    Text("PICK", color = BabPalette.Gold, fontSize = 11.sp, fontWeight = FontWeight.ExtraBold, modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp))
                                }
                            }
                        }
                    }
                }
            } else {
                // Accessible List view (me first, still in, then out latest first; losers move once cards turn)
                val listPlayers = remember(cut, cutMe, verdictPending) {
                    CutOrder.list(cut, cutMe, verdictPending)
                }
                Column(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth()) {
                    listPlayers.forEach { user ->
                        val outRound = cut.eliminatedRounds[user]
                        val didLeave = user in cut.leftPlayers
                        val pendingOut = verdictPending && !didLeave && outRound != null && outRound == (cut.lastRevealRound ?: cut.round)
                        val isAlive = cut.stage == CutStage.GATHER || pendingOut || cut.alive.any { it.equals(user, ignoreCase = true) }
                        val reveal = cut.revealedDraws.firstOrNull { it.username.equals(user, ignoreCase = true) }
                        val prior = cut.historyByUser[user].orEmpty()
                        val drew = cut.drawnSlotsByUser.keys.any { it.equals(user, ignoreCase = true) }
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(8.dp))
                                .background(BabPalette.Surface1.copy(alpha = if (isAlive) 0.9f else 0.45f))
                                .padding(horizontal = 10.dp, vertical = 8.dp),
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(user, color = BabPalette.TextPrimary, fontWeight = FontWeight.SemiBold)
                                if (prior.isNotEmpty()) {
                                    Text(
                                        prior.joinToString(" ") { it.shortLabel },
                                        color = BabPalette.TextDim,
                                        fontSize = 11.sp,
                                    )
                                }
                            }
                            val status = when {
                                cut.winner.equals(user, ignoreCase = true) -> "Winner!"
                                reveal != null -> reveal.card.shortLabel
                                didLeave -> "Left"
                                !isAlive && outRound != null -> "Out · round $outRound"
                                drew -> if (user in cut.autoDrawnUsers) "Auto-drew" else "Drew card"
                                cut.stage == CutStage.GATHER -> "Ready"
                                isAlive -> "Waiting…"
                                else -> "Out"
                            }
                            Text(
                                text = status,
                                color = if (cut.winner.equals(user, ignoreCase = true)) BabPalette.Gold else BabPalette.TextSecondary,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.Bold,
                            )
                        }
                    }
                }
            }

            // Interactive fanned card-slot picker (sends chosen slot integer to server)
            if (canDraw && pickerOpen && cut.freeSlots.isNotEmpty()) {
                Surface(
                    color = BabPalette.Surface1.copy(alpha = 0.95f),
                    shape = RoundedCornerShape(BabRadius.md),
                    border = BorderStroke(1.dp, BabPalette.Gold.copy(alpha = 0.6f)),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier.padding(10.dp),
                    ) {
                        Text(
                            "Pick a card (${cut.freeSlots.size} left)",
                            color = BabPalette.Gold,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Bold,
                        )
                        Row(
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                            modifier = Modifier
                                .fillMaxWidth()
                                .horizontalScroll(rememberScrollState())
                                .padding(vertical = 4.dp),
                        ) {
                            cut.freeSlots.forEach { slot ->
                                val picked = selectedSlot == slot
                                Box(
                                    contentAlignment = Alignment.Center,
                                    modifier = Modifier
                                        .size(width = 36.dp, height = 52.dp)
                                        .offset(y = if (picked) (-6).dp else 0.dp)
                                        .border(
                                            width = if (picked) 2.dp else 1.dp,
                                            color = if (picked) BabPalette.Gold else BabPalette.LineSubtle,
                                            shape = RoundedCornerShape(4.dp),
                                        )
                                        .clickable {
                                            if (picked) {
                                                pickerOpen = false
                                                selectedSlot = null
                                                onDraw(cut.round, slot)
                                            } else {
                                                selectedSlot = slot
                                            }
                                        },
                                ) {
                                    CardBackView(CardBackColor.RED, cornerRadius = 4.dp, smallHint = true, modifier = Modifier.fillMaxSize())
                                }
                            }
                        }
                        if (selectedSlot != null) {
                            Button(
                                onClick = {
                                    val s = selectedSlot
                                    pickerOpen = false
                                    selectedSlot = null
                                    onDraw(cut.round, s)
                                },
                                colors = ButtonDefaults.buttonColors(containerColor = BabPalette.Gold, contentColor = BabPalette.TextOnLight),
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                Text("Draw Card #${selectedSlot!! + 1}", fontWeight = FontWeight.Bold)
                            }
                        }
                    }
                }
            }

            if (canDraw) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                    OutlinedButton(
                        onClick = { pickerOpen = !pickerOpen },
                        border = BorderStroke(1.dp, BabPalette.Gold),
                        modifier = Modifier.weight(1f).heightIn(min = 48.dp),
                    ) {
                        Text(if (pickerOpen) "Hide Fan" else "Pick a Card", color = BabPalette.Gold, fontWeight = FontWeight.Bold)
                    }
                    Button(
                        onClick = {
                            pickerOpen = false
                            val slot = cut.freeSlots.randomOrNull()
                            onDraw(cut.round, slot)
                        },
                        colors = ButtonDefaults.buttonColors(containerColor = BabPalette.Warning, contentColor = BabPalette.TextOnLight),
                        shape = RoundedCornerShape(BabRadius.md),
                        modifier = Modifier.weight(1f).heightIn(min = 48.dp),
                    ) {
                        Text("Quick Draw", fontWeight = FontWeight.Bold, fontSize = 15.sp)
                    }
                }
            } else if (canSayBack) {
                OutlinedButton(
                    onClick = { onDraw(cut.round, null) },
                    border = BorderStroke(1.dp, BabPalette.Primary),
                    modifier = Modifier.fillMaxWidth().heightIn(min = 44.dp),
                ) {
                    Text("We drew for you — tap to draw next round yourself", color = BabPalette.Primary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}
