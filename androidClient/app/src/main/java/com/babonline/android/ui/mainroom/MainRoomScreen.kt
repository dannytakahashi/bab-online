package com.babonline.android.ui.mainroom

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.babonline.android.model.*
import com.babonline.android.push.GamePushAskCopy
import com.babonline.android.store.MainRoomUiState
import com.babonline.android.store.TournamentLobbySlot
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import com.babonline.android.theme.suitColorOnDark
import com.babonline.android.ui.components.ChatPanel
import com.babonline.android.ui.components.GybChip

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun MainRoomScreen(
    state: MainRoomUiState,
    myUsername: String?,
    isAdmin: Boolean,
    canSendActions: Boolean,
    blockedUsers: Set<String>,
    onCreateLobby: (GameMode) -> Unit,
    onCreateTournament: () -> Unit,
    onJoinLobby: (String) -> Unit,
    onSpectateGame: (String) -> Unit,
    onJoinTournament: (String) -> Unit,
    onSpectateTournament: (String) -> Unit,
    onSendChat: (String) -> Unit,
    onDraftChange: (String) -> Unit,
    onOpenStats: () -> Unit,
    onOpenPlayers: () -> Unit,
    onOpenSettings: () -> Unit,
    onOpenAdmin: () -> Unit,
    onInspectUser: (String) -> Unit,
    onReportUser: (String, String?) -> Unit,
    onBlockUser: (String) -> Unit,
    showPushAsk: Boolean = false,
    onPushAskTurnOn: () -> Unit = {},
    onPushAskNotNow: () -> Unit = {},
) {
    var newGameMenuExpanded by remember { mutableStateOf(false) }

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
                title = {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Box {
                            Button(
                                enabled = canSendActions,
                                onClick = { newGameMenuExpanded = true },
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = BabPalette.Primary,
                                    contentColor = BabPalette.TextOnPrimary,
                                    disabledContainerColor = BabPalette.Surface3,
                                    disabledContentColor = BabPalette.TextDim,
                                ),
                                contentPadding = PaddingValues(horizontal = 12.dp, vertical = 6.dp),
                                shape = RoundedCornerShape(BabRadius.md),
                                modifier = Modifier.heightIn(min = 40.dp),
                            ) {
                                Text("♠", fontSize = 15.sp, fontWeight = FontWeight.Bold)
                                Spacer(Modifier.width(5.dp))
                                Text("New Game", fontSize = 14.sp, fontWeight = FontWeight.Bold)
                            }
                            DropdownMenu(
                                expanded = newGameMenuExpanded,
                                onDismissRequest = { newGameMenuExpanded = false },
                                containerColor = BabPalette.Surface2,
                            ) {
                                DropdownMenuItem(
                                    text = {
                                        Column {
                                            Text("Back Alley Bridge", color = BabPalette.TextPrimary, fontWeight = FontWeight.SemiBold)
                                            Text("4 players in two teams.", color = BabPalette.TextSecondary, fontSize = 12.sp)
                                        }
                                    },
                                    onClick = {
                                        newGameMenuExpanded = false
                                        onCreateLobby(GameMode.CLASSIC)
                                    },
                                )
                                DropdownMenuItem(
                                    text = {
                                        Column {
                                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                                Text("Get Your Bid", color = BabPalette.Gold, fontWeight = FontWeight.SemiBold)
                                            }
                                            Text("3 players, no teams. Score only by taking your exact bid.", color = BabPalette.TextSecondary, fontSize = 12.sp)
                                        }
                                    },
                                    onClick = {
                                        newGameMenuExpanded = false
                                        onCreateLobby(GameMode.GYB)
                                    },
                                )
                                HorizontalDivider(color = BabPalette.LineSubtle)
                                DropdownMenuItem(
                                    text = {
                                        Column {
                                            Text("Tournament", color = BabPalette.Warning, fontWeight = FontWeight.SemiBold)
                                            Text("Several rounds, a new partner each round. Top score wins.", color = BabPalette.TextSecondary, fontSize = 12.sp)
                                        }
                                    },
                                    onClick = {
                                        newGameMenuExpanded = false
                                        onCreateTournament()
                                    },
                                )
                            }
                        }

                        IconButton(onClick = onOpenStats, modifier = Modifier.size(44.dp)) {
                            Icon(Icons.Default.EmojiEvents, contentDescription = "Leaderboard & Records", tint = BabPalette.Gold)
                        }
                    }
                },
                actions = {
                    TextButton(
                        onClick = onOpenPlayers,
                        contentPadding = PaddingValues(horizontal = 8.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(8.dp)
                                .background(BabPalette.Success, RoundedCornerShape(4.dp)),
                        )
                        Spacer(Modifier.width(6.dp))
                        Text("${state.onlineCount} online", color = BabPalette.TextSecondary, fontSize = 13.sp)
                    }
                    if (isAdmin) {
                        IconButton(onClick = onOpenAdmin, modifier = Modifier.size(44.dp)) {
                            Icon(Icons.Default.AdminPanelSettings, contentDescription = "Admin Panel", tint = BabPalette.Warning)
                        }
                    }
                    IconButton(onClick = onOpenSettings, modifier = Modifier.size(44.dp)) {
                        Icon(Icons.Default.Settings, contentDescription = "Account Settings", tint = BabPalette.TextSecondary)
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
            if (isWide) {
                Row(modifier = Modifier.fillMaxSize()) {
                    LobbyBrowserPane(
                        state = state,
                        myUsername = myUsername,
                        canSendActions = canSendActions,
                        showPushAsk = showPushAsk,
                        onPushAskTurnOn = onPushAskTurnOn,
                        onPushAskNotNow = onPushAskNotNow,
                        onJoinLobby = onJoinLobby,
                        onSpectateGame = onSpectateGame,
                        onJoinTournament = onJoinTournament,
                        onSpectateTournament = onSpectateTournament,
                        modifier = Modifier.weight(0.55f).fillMaxHeight(),
                    )
                    VerticalDivider(color = BabPalette.LineSubtle)
                    ChatPanel(
                        title = "Main Room Chat",
                        messages = state.messages,
                        blockedUsers = blockedUsers,
                        myUsername = myUsername,
                        draft = state.draftChat,
                        onDraftChange = onDraftChange,
                        onSend = onSendChat,
                        sendEnabled = canSendActions,
                        onInspectUser = onInspectUser,
                        onReportUser = onReportUser,
                        onBlockUser = onBlockUser,
                        modifier = Modifier.weight(0.45f).fillMaxHeight(),
                    )
                }
            } else {
                Column(modifier = Modifier.fillMaxSize()) {
                    LobbyBrowserPane(
                        state = state,
                        myUsername = myUsername,
                        canSendActions = canSendActions,
                        showPushAsk = showPushAsk,
                        onPushAskTurnOn = onPushAskTurnOn,
                        onPushAskNotNow = onPushAskNotNow,
                        onJoinLobby = onJoinLobby,
                        onSpectateGame = onSpectateGame,
                        onJoinTournament = onJoinTournament,
                        onSpectateTournament = onSpectateTournament,
                        modifier = Modifier.weight(0.55f).fillMaxWidth(),
                    )
                    HorizontalDivider(color = BabPalette.LineStrong)
                    ChatPanel(
                        title = "Chat",
                        messages = state.messages,
                        blockedUsers = blockedUsers,
                        myUsername = myUsername,
                        draft = state.draftChat,
                        onDraftChange = onDraftChange,
                        onSend = onSendChat,
                        sendEnabled = canSendActions,
                        onInspectUser = onInspectUser,
                        onReportUser = onReportUser,
                        onBlockUser = onBlockUser,
                        modifier = Modifier.weight(0.45f).fillMaxWidth(),
                    )
                }
            }
        }
    }
}

@Composable
private fun LobbyBrowserPane(
    state: MainRoomUiState,
    myUsername: String?,
    canSendActions: Boolean,
    showPushAsk: Boolean,
    onPushAskTurnOn: () -> Unit,
    onPushAskNotNow: () -> Unit,
    onJoinLobby: (String) -> Unit,
    onSpectateGame: (String) -> Unit,
    onJoinTournament: (String) -> Unit,
    onSpectateTournament: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val isEmpty = state.lobbies.isEmpty() && state.inProgressGames.isEmpty() && state.tournaments.isEmpty()

    if (isEmpty && !showPushAsk) {
        Box(modifier = modifier.padding(24.dp), contentAlignment = Alignment.Center) {
            EmptyMainRoomPlaceholder()
        }
        return
    }

    LazyColumn(
        contentPadding = PaddingValues(12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
        modifier = modifier,
    ) {
        if (showPushAsk) {
            item(key = "push_ask") {
                GamePushAskCard(
                    onTurnOn = onPushAskTurnOn,
                    onNotNow = onPushAskNotNow,
                )
            }
        }

        if (isEmpty) {
            item(key = "empty_room") {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 12.dp, vertical = 28.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    EmptyMainRoomPlaceholder()
                }
            }
        }

        if (state.lobbies.isNotEmpty()) {
            item { SectionLabel("Open Lobbies") }
            items(state.lobbies, key = { "lob_${it.id}" }) { lobby ->
                WaitingLobbyCard(
                    lobby = lobby,
                    myUsername = myUsername,
                    enabled = canSendActions,
                    onJoin = { onJoinLobby(lobby.id) },
                )
            }
        }

        if (state.tournaments.isNotEmpty()) {
            item { SectionLabel("Tournaments", color = BabPalette.Warning) }
            items(state.tournaments, key = { "trn_${it.id}" }) { trn ->
                TournamentSummaryCard(
                    tournament = trn,
                    enabled = canSendActions,
                    onJoin = { onJoinTournament(trn.id) },
                    onSpectate = { onSpectateTournament(trn.id) },
                )
            }
        }

        if (state.inProgressGames.isNotEmpty()) {
            item { SectionLabel("In Progress") }
            items(state.inProgressGames, key = { "game_${it.gameId}" }) { game ->
                InProgressGameCard(
                    game = game,
                    enabled = canSendActions,
                    onSpectate = { onSpectateGame(game.gameId) },
                )
            }
        }
    }
}

@Composable
private fun EmptyMainRoomPlaceholder() {
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            listOf(Suit.SPADES, Suit.HEARTS, Suit.DIAMONDS, Suit.CLUBS).forEach { suit ->
                Text(suit.textSymbol, color = suitColorOnDark(suit), fontSize = 26.sp)
            }
        }
        Text("No games available", color = BabPalette.TextPrimary, fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
        Text("Create one to get started!", color = BabPalette.TextDim, fontSize = 14.sp)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun GamePushAskCard(
    onTurnOn: () -> Unit,
    onNotNow: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Surface(
        color = BabPalette.Surface1,
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, BabPalette.Gold.copy(alpha = 0.6f)),
        modifier = modifier
            .fillMaxWidth()
            .testTag(GamePushAskCopy.TAG_CARD),
    ) {
        Column(
            modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                modifier = Modifier.fillMaxWidth(),
            ) {
                Icon(
                    imageVector = Icons.Default.NotificationsActive,
                    contentDescription = null,
                    tint = BabPalette.Gold,
                    modifier = Modifier
                        .padding(top = 2.dp)
                        .size(22.dp),
                )
                Column(
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                    modifier = Modifier
                        .weight(1f)
                        .semantics(mergeDescendants = true) {},
                ) {
                    Text(
                        text = GamePushAskCopy.TITLE,
                        color = BabPalette.TextPrimary,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.Bold,
                        softWrap = true,
                    )
                    Text(
                        text = GamePushAskCopy.DETAIL,
                        color = BabPalette.TextSecondary,
                        fontSize = 13.sp,
                        softWrap = true,
                    )
                }
            }
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
                verticalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.fillMaxWidth(),
            ) {
                OutlinedButton(
                    onClick = onNotNow,
                    border = BorderStroke(1.dp, BabPalette.LineStrong),
                    colors = ButtonDefaults.outlinedButtonColors(contentColor = BabPalette.TextSecondary),
                    shape = RoundedCornerShape(BabRadius.sm),
                    modifier = Modifier
                        .heightIn(min = 48.dp)
                        .testTag(GamePushAskCopy.TAG_NOT_NOW),
                ) {
                    Text(
                        text = GamePushAskCopy.NOT_NOW,
                        fontWeight = FontWeight.Medium,
                    )
                }
                Button(
                    onClick = onTurnOn,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = BabPalette.Gold,
                        contentColor = BabPalette.TextOnPrimary,
                    ),
                    shape = RoundedCornerShape(BabRadius.sm),
                    modifier = Modifier
                        .heightIn(min = 48.dp)
                        .testTag(GamePushAskCopy.TAG_TURN_ON),
                ) {
                    Text(
                        text = GamePushAskCopy.TURN_ON,
                        fontWeight = FontWeight.Bold,
                    )
                }
            }
        }
    }
}

@Composable
private fun SectionLabel(text: String, color: androidx.compose.ui.graphics.Color = BabPalette.TextSecondary) {
    Text(
        text = text.uppercase(),
        color = color,
        fontSize = 11.sp,
        fontWeight = FontWeight.Bold,
        letterSpacing = 0.8.sp,
        modifier = Modifier.padding(top = 4.dp, bottom = 2.dp, start = 2.dp),
    )
}

@Composable
private fun WaitingLobbyCard(
    lobby: LobbySummary,
    myUsername: String?,
    enabled: Boolean,
    onJoin: () -> Unit,
) {
    val isMember = myUsername != null && lobby.allNames.any { it.equals(myUsername, ignoreCase = true) }
    val isFull = lobby.effectiveCount >= lobby.effectiveCapacity
    val buttonLabel = when {
        isMember -> "Rejoin"
        !isFull -> "Join"
        else -> "Full"
    }

    Surface(
        color = BabPalette.Surface1,
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, BabPalette.LineSubtle),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier.padding(12.dp),
        ) {
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        text = lobby.name,
                        color = BabPalette.TextPrimary,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (lobby.mode == GameMode.GYB) GybChip()
                }
                Text(
                    text = "${lobby.effectiveCount}/${lobby.effectiveCapacity} players",
                    color = if (isFull) BabPalette.TextDim else BabPalette.Success,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Medium,
                )
                if (lobby.allNames.isNotEmpty()) {
                    Text(
                        text = lobby.allNames.joinToString(", "),
                        color = BabPalette.TextSecondary,
                        fontSize = 12.sp,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            Button(
                enabled = enabled && (isMember || !isFull),
                onClick = onJoin,
                colors = ButtonDefaults.buttonColors(
                    containerColor = BabPalette.Primary,
                    contentColor = BabPalette.TextOnPrimary,
                    disabledContainerColor = BabPalette.Surface3,
                    disabledContentColor = BabPalette.TextDim,
                ),
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
                shape = RoundedCornerShape(BabRadius.sm),
                modifier = Modifier.heightIn(min = 40.dp),
            ) {
                Text(buttonLabel, fontWeight = FontWeight.Bold, fontSize = 13.sp)
            }
        }
    }
}

@Composable
private fun InProgressGameCard(
    game: InProgressGame,
    enabled: Boolean,
    onSpectate: () -> Unit,
) {
    val byPos = game.players.associateBy { it.position }
    Surface(
        color = BabPalette.Surface1,
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, BabPalette.LineSubtle),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier.padding(12.dp),
        ) {
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        text = listOfNotNull("Hand ${game.currentHand}", game.watchingText).joinToString(" • "),
                        color = BabPalette.TextSecondary,
                        fontSize = 12.sp,
                    )
                    if (game.mode == GameMode.GYB) GybChip()
                }
                if (game.mode == GameMode.GYB && game.gybScores != null) {
                    val line = (1..3).joinToString("  •  ") { pos ->
                        val name = byPos[pos]?.username ?: "P$pos"
                        "$name: ${game.gybScores.getOrElse(pos - 1) { 0 }}"
                    }
                    Text(line, color = BabPalette.TextPrimary, fontSize = 13.sp, maxLines = 2)
                } else {
                    val t1Names = listOfNotNull(byPos[1]?.username, byPos[3]?.username).joinToString("/")
                    val t2Names = listOfNotNull(byPos[2]?.username, byPos[4]?.username).joinToString("/")
                    Text(
                        text = buildAnnotatedString {
                            withStyle(SpanStyle(color = BabPalette.TeamA, fontWeight = FontWeight.SemiBold)) {
                                append("$t1Names: ${game.score.team1}")
                            }
                            withStyle(SpanStyle(color = BabPalette.TextDim)) { append("  |  ") }
                            withStyle(SpanStyle(color = BabPalette.TeamB, fontWeight = FontWeight.SemiBold)) {
                                append("$t2Names: ${game.score.team2}")
                            }
                        },
                        fontSize = 13.sp,
                        maxLines = 2,
                    )
                }
            }

            OutlinedButton(
                enabled = enabled,
                onClick = onSpectate,
                border = BorderStroke(1.dp, BabPalette.LineStrong),
                contentPadding = PaddingValues(horizontal = 14.dp, vertical = 8.dp),
                shape = RoundedCornerShape(BabRadius.sm),
                modifier = Modifier.heightIn(min = 40.dp),
            ) {
                Text("Spectate", color = BabPalette.TextPrimary, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
            }
        }
    }
}

@Composable
internal fun TournamentSummaryCard(
    tournament: TournamentSummary,
    enabled: Boolean,
    onJoin: () -> Unit,
    onSpectate: () -> Unit,
) {
    val canJoin = TournamentLobbySlot.canJoinInMainRoom(tournament)
    val showSpectate = TournamentLobbySlot.showsSpectateInMainRoom(tournament)
    val stackButtons = canJoin && showSpectate && LocalConfiguration.current.fontScale >= 1.5f
    Surface(
        color = BabPalette.Surface1,
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, BabPalette.Warning.copy(alpha = 0.45f)),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier.padding(12.dp),
        ) {
            Icon(Icons.Default.EmojiEvents, contentDescription = null, tint = BabPalette.Warning, modifier = Modifier.size(22.dp))
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = tournament.name,
                    color = BabPalette.Warning,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.Bold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = "${tournament.playerCount} players • ${tournament.phaseDescription}",
                    color = BabPalette.TextSecondary,
                    fontSize = 12.sp,
                )
            }
            val spectateBtn: @Composable () -> Unit = {
                OutlinedButton(
                    enabled = enabled,
                    onClick = onSpectate,
                    border = BorderStroke(1.dp, BabPalette.Warning.copy(alpha = 0.6f)),
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 8.dp),
                    shape = RoundedCornerShape(BabRadius.sm),
                    modifier = Modifier
                        .heightIn(min = 40.dp)
                        .testTag("mainRoom.tournament.spectate.${tournament.id}"),
                ) {
                    Text("Spectate", color = BabPalette.Warning, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                }
            }
            val joinBtn: @Composable () -> Unit = {
                Button(
                    enabled = enabled,
                    onClick = onJoin,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = BabPalette.Warning,
                        contentColor = BabPalette.TextOnLight,
                    ),
                    contentPadding = PaddingValues(horizontal = 14.dp, vertical = 8.dp),
                    shape = RoundedCornerShape(BabRadius.sm),
                    modifier = Modifier
                        .heightIn(min = 40.dp)
                        .testTag("mainRoom.tournament.join.${tournament.id}"),
                ) {
                    Text("Join", fontWeight = FontWeight.Bold, fontSize = 13.sp)
                }
            }
            // Match web & iPhone order: Spectate (outlined) then Join (filled)
            if (stackButtons) {
                Column(
                    horizontalAlignment = Alignment.End,
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    spectateBtn()
                    joinBtn()
                }
            } else {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (showSpectate) spectateBtn()
                    if (canJoin) joinBtn()
                }
            }
        }
    }
}
