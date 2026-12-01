package com.babonline.android.ui.game

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.Lightbulb
import androidx.compose.material.icons.filled.School
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.babonline.android.model.AssistHint
import com.babonline.android.model.GameMode
import com.babonline.android.model.Suit
import com.babonline.android.model.TableLogEntry
import com.babonline.android.model.TableState
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import com.babonline.android.theme.seatAccentColor
import com.babonline.android.theme.suitColorOnDark

/**
 * Replaces raw Unicode suit characters (`♠ ♥ ♦ ♣`) with text-presentation (`\uFE0E`)
 * 4-color spans so Android NotoColorEmoji never overrides suit colors in prose or log lines.
 */
fun fourColorSuitText(raw: String): AnnotatedString = buildAnnotatedString {
    var i = 0
    while (i < raw.length) {
        val ch = raw[i]
        val suit = when (ch) {
            '\u2660' -> Suit.SPADES
            '\u2665' -> Suit.HEARTS
            '\u2666' -> Suit.DIAMONDS
            '\u2663' -> Suit.CLUBS
            else -> null
        }
        if (suit != null) {
            withStyle(SpanStyle(color = suitColorOnDark(suit), fontWeight = FontWeight.Bold)) {
                append(suit.textSymbol)
            }
            if (i + 1 < raw.length && (raw[i + 1] == '\uFE0E' || raw[i + 1] == '\uFE0F')) {
                i++
            }
        } else {
            append(ch)
        }
        i++
    }
}

@Composable
fun AssistColumnOverlay(
    table: TableState,
    onDismissHint: () -> Unit,
    onDismissTip: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val hint = table.activeHint
    val tip = table.activeTip
    if (hint == null && tip == null) return

    Column(
        verticalArrangement = Arrangement.spacedBy(8.dp),
        modifier = modifier
            .widthIn(max = 380.dp)
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 12.dp),
    ) {
        if (hint != null) {
            AssistHintCard(
                hint = hint,
                watchedName = hint.watchedPosition?.let { table.seats[it]?.ownerName },
                onDismiss = onDismissHint,
            )
        }
        if (tip != null) {
            TutorialTipCard(
                tip = tip,
                watchedName = tip.watchedPosition?.let { table.seats[it]?.ownerName },
                onDismiss = onDismissTip,
            )
        }
    }
}

@Composable
private fun AssistHintCard(
    hint: AssistHint,
    watchedName: String?,
    onDismiss: () -> Unit,
) {
    var expanded by remember(hint.turnKey, hint.headline) { mutableStateOf(false) }
    val confLabel = when (hint.confidence) {
        "only" -> "Only legal card"
        "certain" -> "Sure thing"
        "clear" -> "Clear choice"
        "close" -> "Close call"
        "any" -> "Any card works"
        "quick" -> "Quick suggestion"
        else -> null
    }

    Surface(
        color = BabPalette.Surface1.copy(alpha = 0.96f),
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, BabPalette.Gold.copy(alpha = 0.65f)),
        shadowElevation = 8.dp,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(Icons.Default.Lightbulb, null, tint = BabPalette.Gold, modifier = Modifier.size(16.dp))
                Text(
                    text = if (watchedName != null) "$watchedName's advice" else "Bot Advice",
                    color = BabPalette.Gold,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Bold,
                )
                if (confLabel != null) {
                    Surface(color = BabPalette.Surface2, shape = RoundedCornerShape(BabRadius.pill)) {
                        Text(
                            confLabel,
                            color = BabPalette.TextSecondary,
                            fontSize = 10.sp,
                            modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
                        )
                    }
                }
                Spacer(Modifier.weight(1f))
                IconButton(onClick = onDismiss, modifier = Modifier.size(28.dp)) {
                    Icon(Icons.Default.Close, "Dismiss advice", tint = BabPalette.TextDim, modifier = Modifier.size(16.dp))
                }
            }

            Text(fourColorSuitText(hint.headline), color = BabPalette.TextPrimary, fontSize = 14.sp, fontWeight = FontWeight.Bold)

            hint.reasons.take(2).forEach { reason ->
                Text(fourColorSuitText("• $reason"), color = BabPalette.TextSecondary, fontSize = 12.sp)
            }

            if (!hint.note.isNullOrBlank()) {
                Text(fourColorSuitText(hint.note), color = BabPalette.Warning, fontSize = 12.sp, fontWeight = FontWeight.Medium)
            }

            if (hint.details.isNotEmpty()) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.clickable { expanded = !expanded }.padding(vertical = 2.dp),
                ) {
                    Text("Why?", color = BabPalette.TeamA, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                    Icon(
                        if (expanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore,
                        null,
                        tint = BabPalette.TeamA,
                        modifier = Modifier.size(16.dp),
                    )
                }
                if (expanded) {
                    hint.details.take(4).forEach { d ->
                        Text(fourColorSuitText("  $d"), color = BabPalette.TextDim, fontSize = 11.sp)
                    }
                }
            }

            val showCount = !hint.unlimited && hint.source != "tutorial" && watchedName == null
            val footer = if (showCount) {
                "What our strongest bot would play · Help ${hint.uses} of ${hint.freeUses} free"
            } else {
                "What our strongest bot would play"
            }
            Text(footer, color = BabPalette.TextDim, fontSize = 10.sp)
        }
    }
}

@Composable
private fun TutorialTipCard(
    tip: AssistHint,
    watchedName: String?,
    onDismiss: () -> Unit,
) {
    Surface(
        color = BabPalette.Surface1.copy(alpha = 0.96f),
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, BabPalette.Primary.copy(alpha = 0.6f)),
        shadowElevation = 6.dp,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(Icons.Default.School, null, tint = BabPalette.Primary, modifier = Modifier.size(16.dp))
                Text(
                    text = if (watchedName != null) "$watchedName's tip" else tip.headline.ifEmpty { "Tutorial Tip" },
                    color = BabPalette.Primary,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.weight(1f),
                )
                IconButton(onClick = onDismiss, modifier = Modifier.size(28.dp)) {
                    Icon(Icons.Default.Close, "Dismiss tip", tint = BabPalette.TextDim, modifier = Modifier.size(16.dp))
                }
            }
            val body = tip.reasons.joinToString(" ").ifEmpty { tip.headline }
            Text(body, color = BabPalette.TextSecondary, fontSize = 12.sp)
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun GameLogPanel(
    table: TableState,
    blockedUsers: Set<String>,
    myUsername: String?,
    soundEnabled: Boolean,
    showCloseButton: Boolean,
    onToggleSound: () -> Unit,
    onClose: () -> Unit,
    onSendChat: (String) -> Unit,
    onInspectUser: (String) -> Unit,
    onReportUser: (String, String?) -> Unit,
    onBlockUser: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    var draft by remember { mutableStateOf("") }
    var menuForEntry by remember { mutableStateOf<TableLogEntry?>(null) }
    val listState = rememberLazyListState()

    val visibleEntries = remember(table.log, blockedUsers) {
        table.log.filter { entry ->
            entry.username == null || blockedUsers.none { it.equals(entry.username, ignoreCase = true) }
        }
    }

    LaunchedEffect(visibleEntries.lastOrNull()?.id) {
        if (visibleEntries.isNotEmpty()) {
            listState.animateScrollToItem(visibleEntries.lastIndex)
        }
    }

    // Slash command suggestions
    val slashCommands = remember(table.isPureSpectator, table.isLazy, table.mode, table.assistState) {
        if (table.isPureSpectator) {
            listOf("/leave" to "Exit spectating")
        } else {
            buildList {
                if (table.isLazy) add("/active" to "Take back control from bot")
                else add("/lazy" to "Let a bot play for you")
                add("/leave" to "Exit the game")
                if (table.mode == GameMode.CLASSIC) {
                    val helpDesc = if (table.assistState.unlimited) "Ask a bot for advice"
                    else "Ask a bot for advice (${(table.assistState.freeUses - table.assistState.uses).coerceAtLeast(0)} free left)"
                    add("/help" to helpDesc)
                    add(
                        if (table.assistState.tutorial) "/tutorial off" to "Turn off tutorial guidance"
                        else "/tutorial on" to "Turn on tutorial guidance"
                    )
                }
            }
        }
    }
    val matchingCommands = remember(draft, slashCommands) {
        if (draft.startsWith("/")) {
            val q = draft.lowercase()
            slashCommands.filter { it.first.startsWith(q) }.ifEmpty { slashCommands }
        } else emptyList()
    }

    Surface(
        color = BabPalette.Surface1,
        border = BorderStroke(1.dp, BabPalette.LineSubtle),
        modifier = modifier.fillMaxHeight(),
    ) {
        Column(modifier = Modifier.fillMaxSize().statusBarsPadding().imePadding()) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp),
            ) {
                Text("Game Log", color = BabPalette.TextPrimary, fontWeight = FontWeight.Bold, fontSize = 16.sp, modifier = Modifier.weight(1f))
                IconButton(onClick = onToggleSound) {
                    Icon(
                        imageVector = if (soundEnabled) Icons.AutoMirrored.Filled.VolumeUp else Icons.AutoMirrored.Filled.VolumeOff,
                        contentDescription = if (soundEnabled) "Mute sounds" else "Unmute sounds",
                        tint = if (soundEnabled) BabPalette.TextPrimary else BabPalette.TextDim,
                    )
                }
                if (showCloseButton) {
                    IconButton(onClick = onClose) {
                        Icon(Icons.Default.Close, contentDescription = "Close log", tint = BabPalette.TextSecondary)
                    }
                }
            }
            HorizontalDivider(color = BabPalette.LineSubtle)

            LazyColumn(
                state = listState,
                contentPadding = PaddingValues(10.dp),
                verticalArrangement = Arrangement.spacedBy(5.dp),
                modifier = Modifier.weight(1f).fillMaxWidth(),
            ) {
                items(visibleEntries, key = { it.id }) { entry ->
                    GameLogRow(
                        entry = entry,
                        mode = table.mode,
                        isSelf = myUsername != null && entry.username.equals(myUsername, ignoreCase = true),
                        menuOpen = menuForEntry?.id == entry.id,
                        onLongPress = { if (entry.username != null) menuForEntry = entry },
                        onDismissMenu = { menuForEntry = null },
                        onInspect = { entry.username?.let(onInspectUser) },
                        onReport = { entry.username?.let { onReportUser(it, entry.message) } },
                        onBlock = { entry.username?.let(onBlockUser) },
                    )
                }
            }

            if (matchingCommands.isNotEmpty()) {
                HorizontalDivider(color = BabPalette.LineSubtle)
                Column(modifier = Modifier.fillMaxWidth().background(BabPalette.Surface2)) {
                    matchingCommands.forEach { (cmd, desc) ->
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    onSendChat(cmd)
                                    draft = ""
                                }
                                .padding(horizontal = 12.dp, vertical = 8.dp),
                        ) {
                            Text(cmd, color = BabPalette.Primary, fontWeight = FontWeight.Bold, fontSize = 13.sp)
                            Text(desc, color = BabPalette.TextSecondary, fontSize = 12.sp)
                        }
                    }
                }
            }

            HorizontalDivider(color = BabPalette.LineSubtle)
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                modifier = Modifier.fillMaxWidth().navigationBarsPadding().padding(8.dp),
            ) {
                OutlinedTextField(
                    value = draft,
                    onValueChange = { if (it.length <= 500) draft = it },
                    placeholder = { Text("Chat or /command…", color = BabPalette.TextDim, fontSize = 13.sp) },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                    keyboardActions = KeyboardActions(
                        onSend = {
                            if (draft.isNotBlank()) {
                                onSendChat(draft.trim())
                                draft = ""
                            }
                        }
                    ),
                    modifier = Modifier.weight(1f),
                )
                IconButton(
                    enabled = draft.isNotBlank(),
                    onClick = {
                        val msg = draft.trim()
                        if (msg.isNotEmpty()) {
                            onSendChat(msg)
                            draft = ""
                        }
                    },
                ) {
                    Icon(
                        Icons.AutoMirrored.Filled.Send,
                        contentDescription = "Send",
                        tint = if (draft.isNotBlank()) BabPalette.Primary else BabPalette.TextDim,
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun GameLogRow(
    entry: TableLogEntry,
    mode: GameMode,
    isSelf: Boolean,
    menuOpen: Boolean,
    onLongPress: () -> Unit,
    onDismissMenu: () -> Unit,
    onInspect: () -> Unit,
    onReport: () -> Unit,
    onBlock: () -> Unit,
) {
    val accent: Color? = when {
        entry.fault != null -> BabPalette.DangerText
        entry.help != null -> BabPalette.Gold
        entry.tutorial != null -> BabPalette.Primary
        else -> null
    }

    Box {
        if (accent != null) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(6.dp))
                    .background(accent.copy(alpha = 0.12f))
                    .padding(horizontal = 8.dp, vertical = 5.dp),
            ) {
                Box(modifier = Modifier.width(3.dp).height(16.dp).background(accent, RoundedCornerShape(2.dp)))
                Spacer(Modifier.width(8.dp))
                Text(entry.message, color = accent, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            }
        } else if (entry.type == "chat" && entry.username != null) {
            val nameColor = when {
                entry.isSpectator -> BabPalette.Success
                entry.position != null -> seatAccentColor(entry.position, mode)
                else -> BabPalette.TextPrimary
            }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(4.dp))
                    .combinedClickable(onClick = {}, onLongClick = onLongPress)
                    .padding(vertical = 2.dp),
            ) {
                Text("${entry.username}: ", color = nameColor, fontWeight = FontWeight.Bold, fontSize = 13.sp)
                Text(entry.message, color = BabPalette.TextPrimary, fontSize = 13.sp, modifier = Modifier.weight(1f))
            }
        } else {
            Text(
                text = fourColorSuitText(entry.message),
                color = BabPalette.TextDim,
                fontSize = 12.sp,
                fontStyle = FontStyle.Italic,
            )
        }

        DropdownMenu(
            expanded = menuOpen,
            onDismissRequest = onDismissMenu,
            containerColor = BabPalette.Surface2,
        ) {
            DropdownMenuItem(text = { Text("View Profile") }, onClick = { onDismissMenu(); onInspect() })
            if (!isSelf) {
                DropdownMenuItem(text = { Text("Report", color = BabPalette.Warning) }, onClick = { onDismissMenu(); onReport() })
                DropdownMenuItem(text = { Text("Block", color = BabPalette.DangerText) }, onClick = { onDismissMenu(); onBlock() })
            }
        }
    }
}
