package com.babonline.android.ui.lobby

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.babonline.android.model.GameMode
import com.babonline.android.model.LobbyMember
import com.babonline.android.model.LobbyState
import com.babonline.android.store.VoiceUiState
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import com.babonline.android.ui.components.BabAvatar
import com.babonline.android.ui.components.ChatPanel
import com.babonline.android.ui.components.GybChip
import com.babonline.android.ui.game.VoiceMuteButton

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GameLobbyScreen(
    lobby: LobbyState,
    myUsername: String?,
    canSendActions: Boolean,
    blockedUsers: Set<String>,
    voice: VoiceUiState,
    onLeave: () -> Unit,
    onToggleReady: (Boolean) -> Unit,
    onAddBot: () -> Unit,
    onRemoveBot: (String) -> Unit,
    onReleaseHold: (String) -> Unit,
    onToggleRotatePartners: (Boolean) -> Unit,
    onSendChat: (String) -> Unit,
    onToggleVoiceMute: () -> Unit,
    onOpenVoicePanel: () -> Unit,
    onInspectUser: (String) -> Unit,
    onReportUser: (String, String?) -> Unit,
    onBlockUser: (String) -> Unit,
) {
    var draft by remember { mutableStateOf("") }
    val actionsEnabled = canSendActions && lobby.rejoiningLobbyId == null
    val canLeave = actionsEnabled || lobby.rejoiningLobbyId != null
    // Always intercept Back in the lobby (matching TournamentLobbyScreen) so offline Back never exits the app (`social-7`).
    BackHandler { if (canLeave) onLeave() }
    val me = lobby.members.firstOrNull { myUsername != null && it.username.equals(myUsername, ignoreCase = true) }
    val amReady = me?.ready == true
    val amHost = myUsername != null && lobby.host.equals(myUsername, ignoreCase = true)
    val hostIsHeld = lobby.members.firstOrNull { it.username.equals(lobby.host, ignoreCase = true) }?.returning == true
    val canReleaseHolds = amHost || hostIsHeld
    val tableFullWithoutMe = me != null && !me.playing && lobby.readyCount >= lobby.seatLimit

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
                    IconButton(enabled = canLeave, onClick = onLeave) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Leave Lobby", tint = BabPalette.TextPrimary)
                    }
                },
                title = {
                    Column {
                        Text(
                            text = lobby.name.ifEmpty { "Game Lobby" },
                            fontSize = 17.sp,
                            fontWeight = FontWeight.Bold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Text(
                            text = "Ready ${lobby.readyCount}/${lobby.seatLimit}",
                            color = BabPalette.Primary,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                },
                actions = {
                    if (voice.isActive) {
                        VoiceMuteButton(
                            voice = voice,
                            onToggleMute = onToggleVoiceMute,
                            onLongPressOpenPanel = onOpenVoicePanel,
                            modifier = Modifier.padding(end = 8.dp),
                        )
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
            if (isWide) {
                Row(modifier = Modifier.fillMaxSize()) {
                    LobbyRosterColumn(
                        lobby = lobby,
                        myUsername = myUsername,
                        amReady = amReady,
                        amHost = amHost,
                        canReleaseHolds = canReleaseHolds,
                        tableFullWithoutMe = tableFullWithoutMe,
                        actionsEnabled = actionsEnabled,
                        showPinnedReadyBar = true,
                        onToggleReady = onToggleReady,
                        onAddBot = onAddBot,
                        onRemoveBot = onRemoveBot,
                        onReleaseHold = onReleaseHold,
                        onToggleRotatePartners = onToggleRotatePartners,
                        onInspectUser = onInspectUser,
                        modifier = Modifier.weight(0.55f).fillMaxHeight(),
                    )
                    VerticalDivider(color = BabPalette.LineSubtle)
                    ChatPanel(
                        title = "Lobby Chat",
                        messages = lobby.messages,
                        blockedUsers = blockedUsers,
                        myUsername = myUsername,
                        draft = draft,
                        onDraftChange = { draft = it },
                        onSend = onSendChat,
                        sendEnabled = actionsEnabled,
                        onInspectUser = onInspectUser,
                        onReportUser = onReportUser,
                        onBlockUser = onBlockUser,
                        modifier = Modifier.weight(0.45f).fillMaxHeight(),
                    )
                }
            } else {
                // D11 & r5-sheets-5: Ready button is at the bottom UNDER chat; hide while keyboard is open so chat isn't squeezed
                Column(modifier = Modifier.fillMaxSize()) {
                    LobbyRosterColumn(
                        lobby = lobby,
                        myUsername = myUsername,
                        amReady = amReady,
                        amHost = amHost,
                        canReleaseHolds = canReleaseHolds,
                        tableFullWithoutMe = tableFullWithoutMe,
                        actionsEnabled = actionsEnabled,
                        showPinnedReadyBar = false,
                        onToggleReady = onToggleReady,
                        onAddBot = onAddBot,
                        onRemoveBot = onRemoveBot,
                        onReleaseHold = onReleaseHold,
                        onToggleRotatePartners = onToggleRotatePartners,
                        onInspectUser = onInspectUser,
                        modifier = Modifier.weight(if (imeVisible) 0.36f else 0.54f).fillMaxWidth(),
                    )
                    HorizontalDivider(color = BabPalette.LineStrong)
                    ChatPanel(
                        title = "Lobby Chat",
                        messages = lobby.messages,
                        blockedUsers = blockedUsers,
                        myUsername = myUsername,
                        draft = draft,
                        onDraftChange = { draft = it },
                        onSend = onSendChat,
                        sendEnabled = actionsEnabled,
                        onInspectUser = onInspectUser,
                        onReportUser = onReportUser,
                        onBlockUser = onBlockUser,
                        modifier = Modifier.weight(if (imeVisible) 0.64f else 0.46f).fillMaxWidth(),
                    )
                    if (!imeVisible) {
                        LobbyReadyButtonBar(
                            amReady = amReady,
                            tableFullWithoutMe = tableFullWithoutMe,
                            actionsEnabled = actionsEnabled,
                            onToggleReady = onToggleReady,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun LobbyRosterColumn(
    lobby: LobbyState,
    myUsername: String?,
    amReady: Boolean,
    amHost: Boolean,
    canReleaseHolds: Boolean,
    tableFullWithoutMe: Boolean,
    actionsEnabled: Boolean,
    showPinnedReadyBar: Boolean = true,
    onToggleReady: (Boolean) -> Unit,
    onAddBot: () -> Unit,
    onRemoveBot: (String) -> Unit,
    onReleaseHold: (String) -> Unit,
    onToggleRotatePartners: (Boolean) -> Unit,
    onInspectUser: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val emptySeats = (lobby.seatLimit - lobby.members.size - lobby.expected.size).coerceAtLeast(0)
    val isFamily = lobby.members.size > lobby.seatLimit

    Column(modifier = modifier) {
        LazyColumn(
            contentPadding = PaddingValues(12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.weight(1f).fillMaxWidth(),
        ) {
            if (lobby.mode == GameMode.GYB) {
                item {
                    Surface(
                        color = BabPalette.Gold.copy(alpha = 0.10f),
                        shape = RoundedCornerShape(BabRadius.md),
                        border = BorderStroke(1.dp, BabPalette.Gold.copy(alpha = 0.45f)),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Column(modifier = Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            GybChip()
                            Text(
                                "3 players, no teams. Score only by taking exactly what you bid.",
                                color = BabPalette.TextSecondary,
                                fontSize = 12.sp,
                            )
                        }
                    }
                }
            }

            items(lobby.members, key = { "${it.socketId}_${it.username}" }) { member ->
                LobbyMemberRow(
                    member = member,
                    isSelf = myUsername != null && member.username.equals(myUsername, ignoreCase = true),
                    isHost = lobby.host != null && member.username.equals(lobby.host, ignoreCase = true),
                    isFamily = isFamily,
                    canReleaseHold = canReleaseHolds && member.returning,
                    actionsEnabled = actionsEnabled,
                    onRemoveBot = { onRemoveBot(member.socketId) },
                    onReleaseHold = { onReleaseHold(member.username) },
                    onClick = { if (!member.isBot) onInspectUser(member.username) },
                )
            }

            items(emptySeats) { idx ->
                Surface(
                    color = BabPalette.Surface1.copy(alpha = 0.5f),
                    shape = RoundedCornerShape(BabRadius.md),
                    border = BorderStroke(1.dp, BabPalette.LineSubtle),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text(
                        text = "Waiting for player…",
                        color = BabPalette.TextDim,
                        fontStyle = FontStyle.Italic,
                        fontSize = 14.sp,
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 14.dp),
                    )
                }
            }

            if (lobby.expected.isNotEmpty()) {
                item {
                    Surface(
                        color = BabPalette.Surface1,
                        shape = RoundedCornerShape(BabRadius.md),
                        border = BorderStroke(1.dp, BabPalette.LineSubtle),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text("Expected", color = BabPalette.TextSecondary, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                            lobby.expected.forEach { expectedName ->
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    modifier = Modifier.fillMaxWidth(),
                                ) {
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(expectedName, color = BabPalette.TextPrimary.copy(alpha = 0.7f), fontSize = 14.sp)
                                        Text("Not back yet", color = BabPalette.TextDim, fontSize = 12.sp, fontStyle = FontStyle.Italic)
                                    }
                                    if (canReleaseHolds) {
                                        OutlinedButton(
                                            enabled = actionsEnabled,
                                            onClick = { onReleaseHold(expectedName) },
                                            contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp),
                                        ) {
                                            Text("Don't wait", fontSize = 12.sp)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            if (lobby.canAddBot()) {
                item {
                    OutlinedButton(
                        enabled = actionsEnabled,
                        onClick = onAddBot,
                        border = BorderStroke(1.dp, BabPalette.LineStrong),
                        shape = RoundedCornerShape(BabRadius.md),
                        modifier = Modifier.fillMaxWidth().heightIn(min = 44.dp),
                    ) {
                        Icon(Icons.Default.Add, contentDescription = null, tint = BabPalette.TextPrimary, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("Add Bot", color = BabPalette.TextPrimary, fontWeight = FontWeight.SemiBold)
                    }
                }
            }

            if (lobby.hasSettings) {
                // only while more people are here than the table seats (owner 2026-12-02)
                if (lobby.members.size > lobby.seatLimit) item {
                    Text(
                        text = "The first ${lobby.seatLimit} to tap Ready play; everyone else watches and can talk.",
                        color = BabPalette.TextDim,
                        fontSize = 12.sp,
                        modifier = Modifier.padding(horizontal = 4.dp, vertical = 2.dp),
                    )
                }

                // Rotate partners: the host's switch; everyone else only the line while it is on
                // (owner 2026-12-06: a read-only switch that did nothing confused a player)
                val rotateShown = com.babonline.android.store.RotatePartnersCopy.shown(amHost, lobby.rotatePartners)
                if (lobby.mode != GameMode.GYB && rotateShown != com.babonline.android.store.RotatePartnersCopy.Shown.NONE) {
                    item {
                        Surface(
                            color = BabPalette.Surface1,
                            shape = RoundedCornerShape(BabRadius.md),
                            border = BorderStroke(1.dp, BabPalette.LineSubtle),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            if (rotateShown == com.babonline.android.store.RotatePartnersCopy.Shown.HOST_SWITCH) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                                ) {
                                    // the label alone (owner 2026-12-02: "least recently" confused people)
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            com.babonline.android.store.RotatePartnersCopy.LABEL,
                                            color = BabPalette.TextPrimary,
                                            fontSize = 14.sp,
                                            fontWeight = FontWeight.SemiBold,
                                        )
                                    }
                                    Switch(
                                        checked = lobby.rotatePartners,
                                        enabled = actionsEnabled,
                                        onCheckedChange = onToggleRotatePartners,
                                    )
                                }
                            } else {
                                Text(
                                    com.babonline.android.store.RotatePartnersCopy.ON_NOTE,
                                    color = BabPalette.TextSecondary,
                                    fontSize = 14.sp,
                                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
                                )
                            }
                        }
                    }
                }
            }
        }

        if (showPinnedReadyBar) {
            LobbyReadyButtonBar(
                amReady = amReady,
                tableFullWithoutMe = tableFullWithoutMe,
                actionsEnabled = actionsEnabled,
                onToggleReady = onToggleReady,
            )
        }
    }
}

@Composable
private fun LobbyReadyButtonBar(
    amReady: Boolean,
    tableFullWithoutMe: Boolean,
    actionsEnabled: Boolean,
    onToggleReady: (Boolean) -> Unit,
) {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .background(BabPalette.Surface0)
            .padding(horizontal = 12.dp, vertical = 10.dp),
    ) {
        Button(
            enabled = actionsEnabled && !tableFullWithoutMe,
            onClick = { onToggleReady(!amReady) },
            colors = ButtonDefaults.buttonColors(
                containerColor = when {
                    tableFullWithoutMe -> BabPalette.Surface3
                    amReady -> BabPalette.DangerSolid
                    else -> BabPalette.Primary
                },
                contentColor = when {
                    tableFullWithoutMe -> BabPalette.TextDim
                    amReady -> BabPalette.TextPrimary
                    else -> BabPalette.TextOnPrimary
                },
            ),
            shape = RoundedCornerShape(BabRadius.md),
            modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
        ) {
            Text(
                text = when {
                    tableFullWithoutMe -> "Table full — you'll watch"
                    amReady -> "Unready"
                    else -> "Ready"
                },
                fontWeight = FontWeight.Bold,
                fontSize = 16.sp,
            )
        }
    }
}

@Composable
private fun LobbyMemberRow(
    member: LobbyMember,
    isSelf: Boolean,
    isHost: Boolean,
    isFamily: Boolean,
    canReleaseHold: Boolean,
    actionsEnabled: Boolean,
    onRemoveBot: () -> Unit,
    onReleaseHold: () -> Unit,
    onClick: () -> Unit,
) {
    val dimmed = member.returning || member.reconnecting
    val subStatus: Pair<String, androidx.compose.ui.graphics.Color>? = when {
        member.returning -> "Not back yet" to BabPalette.TextDim
        member.reconnecting -> "Reconnecting…" to BabPalette.Warning
        member.onResults && !isSelf && !member.ready && !member.isBot -> "Still on the results" to BabPalette.TextDim
        isFamily && member.playing -> "Playing" to BabPalette.Success
        isFamily && !member.playing && member.isBot -> "Sitting out" to BabPalette.TextDim
        isFamily && !member.playing -> "Will watch" to BabPalette.TextSecondary
        else -> null
    }

    Surface(
        onClick = onClick,
        color = BabPalette.Surface1,
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, if (isSelf) BabPalette.Primary.copy(alpha = 0.45f) else BabPalette.LineSubtle),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
        ) {
            BabAvatar(
                username = member.username,
                isBot = member.isBot,
                size = 38.dp,
                ringColor = if (isSelf) BabPalette.Primary else null,
                modifier = Modifier.alpha(if (dimmed) 0.65f else 1f),
            )

            Column(modifier = Modifier.weight(1f).alpha(if (dimmed) 0.7f else 1f)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        text = buildString {
                            append(member.username)
                            if (isSelf) append(" (you)")
                            if (isHost) append(" (host)")
                        },
                        color = BabPalette.TextPrimary,
                        fontSize = 14.sp,
                        fontWeight = if (isSelf) FontWeight.Bold else FontWeight.Medium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (member.isBot) {
                        Surface(
                            color = BabPalette.Warning.copy(alpha = 0.18f),
                            shape = RoundedCornerShape(4.dp),
                        ) {
                            Text(
                                "BOT",
                                color = BabPalette.Warning,
                                fontSize = 10.sp,
                                fontWeight = FontWeight.Bold,
                                modifier = Modifier.padding(horizontal = 5.dp, vertical = 1.dp),
                            )
                        }
                    }
                }
                if (subStatus != null) {
                    Text(
                        text = subStatus.first,
                        color = subStatus.second,
                        fontSize = 12.sp,
                        fontStyle = if (dimmed || member.onResults) FontStyle.Italic else FontStyle.Normal,
                    )
                }
            }

            if (canReleaseHold) {
                OutlinedButton(
                    enabled = actionsEnabled,
                    onClick = onReleaseHold,
                    contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp),
                ) {
                    Text("Don't wait", fontSize = 12.sp, color = BabPalette.TextPrimary)
                }
            }

            if (member.isBot && !member.ready) {
                IconButton(
                    enabled = actionsEnabled,
                    onClick = onRemoveBot,
                    modifier = Modifier.size(40.dp),
                ) {
                    Icon(Icons.Default.Close, contentDescription = "Remove ${member.username}", tint = BabPalette.TextSecondary)
                }
            }

            Icon(
                imageVector = if (member.ready) Icons.Default.CheckCircle else Icons.Default.RadioButtonUnchecked,
                contentDescription = if (member.ready) "Ready" else "Not ready",
                tint = if (member.ready) BabPalette.Success else BabPalette.TextDim,
                modifier = Modifier.size(22.dp),
            )
        }
    }
}
