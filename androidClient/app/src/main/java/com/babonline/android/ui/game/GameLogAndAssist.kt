package com.babonline.android.ui.game

import android.text.format.DateFormat
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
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
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import kotlinx.coroutines.delay
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.babonline.android.model.AssistHint
import com.babonline.android.model.GameMode
import com.babonline.android.model.Suit
import com.babonline.android.model.TableLogEntry
import com.babonline.android.model.TableState
import com.babonline.android.store.AssistRules
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import com.babonline.android.theme.seatAccentColor
import com.babonline.android.theme.suitColorOnDark
import com.babonline.android.util.ChatTimestamps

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

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun AssistColumnOverlay(
    table: TableState,
    onDismissHint: () -> Unit,
    onDismissTip: () -> Unit,
    modifier: Modifier = Modifier,
    docked: Boolean = false,
    tight: Boolean = false,
) {
    val hint = table.activeHint
    val tip = table.activeTip
    if (hint == null && tip == null) return

    val scroll = rememberScrollState()
    val headline = remember { BringIntoViewRequester() }
    var headlineSize by remember { mutableStateOf(IntSize.Zero) }
    val cueHeightPx = with(LocalDensity.current) { SCROLL_CUE_HEIGHT.toPx() }
    // With little height a tip above pushes the advice out of sight: scroll until its bid or card shows, clear of the cue
    LaunchedEffect(hint?.turnKey, hint?.headline, tip) {
        withFrameNanos { }
        if (hint != null) headline.bringIntoView(Rect(0f, 0f, headlineSize.width.toFloat(), headlineSize.height + cueHeightPx)) else scroll.scrollTo(0)
    }
    Box(modifier = modifier.widthIn(max = 380.dp).fillMaxWidth().testTag("assist_column")) {
        Column(
            verticalArrangement = Arrangement.spacedBy(6.dp),
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(scroll)
                .padding(horizontal = if (docked) 0.dp else 12.dp),
        ) {
            // M11: Show rule tip ABOVE bot advice (matching iOS) so tutorial tips are never hidden or lost when both arrive together.
            if (tip != null) {
                TutorialTipCard(
                    tip = tip,
                    watchedName = tip.watchedPosition?.let { table.seats[it]?.ownerName },
                    tight = tight,
                    onDismiss = onDismissTip,
                )
            }
            if (hint != null) {
                AssistHintCard(
                    hint = hint,
                    tutorialOn = table.assistState.tutorial,
                    watchedName = hint.watchedPosition?.let { table.seats[it]?.ownerName },
                    tight = tight,
                    headlineModifier = Modifier.bringIntoViewRequester(headline).onSizeChanged { headlineSize = it },
                    onDismiss = onDismissHint,
                )
            }
        }
        if (scroll.canScrollBackward) ScrollCue(Icons.Default.ExpandLess, Modifier.align(Alignment.TopCenter))
        if (scroll.canScrollForward) ScrollCue(Icons.Default.ExpandMore, Modifier.align(Alignment.BottomCenter))
    }
}

private val SCROLL_CUE_HEIGHT = 12.dp

/** Says that a scrolling card goes on above or below. */
@Composable
private fun ScrollCue(icon: ImageVector, modifier: Modifier) {
    Icon(
        icon,
        contentDescription = null,
        tint = BabPalette.TextPrimary,
        modifier = modifier
            .clip(RoundedCornerShape(BabRadius.pill))
            .background(BabPalette.Surface3.copy(alpha = 0.85f))
            .size(width = 28.dp, height = SCROLL_CUE_HEIGHT),
    )
}

@Composable
private fun AssistHintCard(
    hint: AssistHint,
    tutorialOn: Boolean,
    watchedName: String?,
    tight: Boolean,
    headlineModifier: Modifier,
    onDismiss: () -> Unit,
) {
    var expanded by remember(hint.turnKey, hint.headline) { mutableStateOf(false) }
    val isStatus = hint.kind == "status"
    val confLabel = AssistRules.confidenceLabel(hint)
    val footer = AssistRules.footer(hint, tutorial = tutorialOn)

    Surface(
        color = BabPalette.Surface1.copy(alpha = 0.96f),
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, if (isStatus) BabPalette.LineStrong else BabPalette.Gold.copy(alpha = 0.65f)),
        shadowElevation = 8.dp,
        modifier = Modifier.fillMaxWidth(),
    ) {
        if (isStatus) {
            // Status reply (gap-parity-3): neutral card without "Bot Advice" title or footer.
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
            ) {
                Text(
                    fourColorSuitText(hint.headline),
                    color = BabPalette.TextPrimary,
                    fontSize = 13.sp,
                    modifier = Modifier.weight(1f),
                )
                IconButton(onClick = onDismiss, modifier = Modifier.size(28.dp)) {
                    Icon(Icons.Default.Close, "Dismiss notice", tint = BabPalette.TextDim, modifier = Modifier.size(16.dp))
                }
            }
            return@Surface
        }
        Column(modifier = Modifier.padding(if (tight) 8.dp else 12.dp), verticalArrangement = Arrangement.spacedBy(if (tight) 2.dp else 6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(Icons.Default.Lightbulb, null, tint = BabPalette.Gold, modifier = Modifier.size(16.dp))
                // The title gives way in a narrow dock, so the close button always keeps its size
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    modifier = Modifier.weight(1f),
                ) {
                    Text(
                        text = if (watchedName != null) "$watchedName's advice" else "Bot Advice",
                        color = BabPalette.Gold,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    if (confLabel != null && !tight) {
                        Surface(color = BabPalette.Surface2, shape = RoundedCornerShape(BabRadius.pill)) {
                            Text(
                                confLabel,
                                color = BabPalette.TextSecondary,
                                fontSize = 10.sp,
                                modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
                            )
                        }
                    }
                }
                IconButton(onClick = onDismiss, modifier = Modifier.size(28.dp)) {
                    Icon(Icons.Default.Close, "Dismiss advice", tint = BabPalette.TextDim, modifier = Modifier.size(16.dp))
                }
            }

            Text(
                fourColorSuitText(hint.headline),
                color = BabPalette.TextPrimary,
                fontSize = 14.sp,
                fontWeight = FontWeight.Bold,
                modifier = headlineModifier,
            )
            if (confLabel != null && tight) Text(confLabel, color = BabPalette.TextDim, fontSize = 10.sp)

            hint.reasons.take(2).forEach { reason ->
                Text(fourColorSuitText("• $reason"), color = BabPalette.TextSecondary, fontSize = 12.sp)
            }

            if (!hint.note.isNullOrBlank() && watchedName == null) {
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

            if (footer != null) {
                Text(footer, color = BabPalette.TextDim, fontSize = 10.sp)
            }
        }
    }
}

@Composable
private fun TutorialTipCard(
    tip: AssistHint,
    watchedName: String?,
    tight: Boolean,
    onDismiss: () -> Unit,
) {
    Surface(
        color = BabPalette.Surface1.copy(alpha = 0.96f),
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, BabPalette.Primary.copy(alpha = 0.6f)),
        shadowElevation = 6.dp,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(modifier = Modifier.padding(if (tight) 8.dp else 12.dp), verticalArrangement = Arrangement.spacedBy(if (tight) 2.dp else 4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                // A narrow dock has room for the title only (it would break inside a word)
                if (!tight) {
                    Icon(Icons.Default.School, null, tint = BabPalette.Primary, modifier = Modifier.size(16.dp))
                }
                Text(
                    text = if (watchedName != null) "$watchedName's tip" else tip.headline.ifEmpty { "Tutorial Tip" },
                    color = BabPalette.Primary,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Bold,
                    maxLines = if (tight) 1 else Int.MAX_VALUE,
                    overflow = TextOverflow.Ellipsis,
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
    val freeHelpGame = remember(table.assistState, table.seats) { AssistRules.isFreeHelpGame(table) }
    val slashCommands = remember(table.isPureSpectator, table.isLazy, table.mode, table.assistState, freeHelpGame) {
        if (table.isPureSpectator) {
            listOf("/leave" to "Exit spectating")
        } else {
            buildList {
                if (table.isLazy) add("/active" to "Take back control from bot")
                else add("/lazy" to "Let a bot play for you")
                add("/leave" to "Exit the game")
                if (table.mode == GameMode.CLASSIC) {
                    add("/help" to AssistRules.helpDescription(table.assistState, freeHelpGame))
                    add(
                        if (table.assistState.tutorial) "/tutorial off" to "Turn off the tutorial"
                        else "/tutorial on" to "Tutorial: tips and advice every turn"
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
    val context = LocalContext.current
    val is24Hour = DateFormat.is24HourFormat(context)
    var nowMinuteMs by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(60_000L)
            nowMinuteMs = System.currentTimeMillis()
        }
    }
    val logDividers = remember(visibleEntries) {
        ChatTimestamps.dividerIndices(visibleEntries.map { it.timestampMs })
    }

    Surface(
        color = BabPalette.Surface1,
        border = BorderStroke(1.dp, BabPalette.LineSubtle),
        modifier = modifier.fillMaxHeight(),
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                // Drawer sits on the right edge: pad End + Top only so left-side camera cutouts don't shrink it (r4-ui-6).
                .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.End + WindowInsetsSides.Top))
                .imePadding(),
        ) {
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
                itemsIndexed(visibleEntries, key = { _, e -> e.id }) { idx, entry ->
                    if (idx in logDividers) {
                        Text(
                            text = ChatTimestamps.label(entry.timestampMs, nowMs = nowMinuteMs, is24Hour = is24Hour),
                            color = BabPalette.TextDim,
                            fontSize = 11.sp,
                            textAlign = TextAlign.Center,
                            modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
                        )
                    }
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
                    textStyle = LocalTextStyle.current.copy(textDirection = TextDirection.Content),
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
        entry.tutorial != null -> BabPalette.Gold  // like /help (owner 2026-12-07; was the cap's green)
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
        } else if (entry.type == "chat" && entry.username != null && entry.isSpectator) {
            // A spectator's line (also a seat owner watching): the fault/help/tutorial chrome in the
            // spectator green, the badge's eye first, the name green and the message plain
            // (owner 2026-12-07: spectator chat is hard to notice). The eye and the "name: message"
            // shape keep it apart from the tutorial's near-identical green.
            val spectatorGreen = BabPalette.Success
            Row(
                verticalAlignment = Alignment.Top,
                modifier = Modifier
                    .fillMaxWidth()
                    .testTag("logSpectatorRow")
                    .clip(RoundedCornerShape(6.dp))
                    .background(spectatorGreen.copy(alpha = 0.12f))
                    .combinedClickable(onClick = {}, onLongClick = onLongPress)
                    .semantics(mergeDescendants = true) { contentDescription = "${entry.username}, watching: ${entry.message}" }
                    .padding(horizontal = 8.dp, vertical = 5.dp),
            ) {
                Box(modifier = Modifier.width(3.dp).height(16.dp).background(spectatorGreen, RoundedCornerShape(2.dp)))
                Spacer(Modifier.width(8.dp))
                Icon(
                    Icons.Default.Visibility,
                    contentDescription = null,
                    tint = spectatorGreen,
                    // on the first line, so a long message wraps under it
                    modifier = Modifier.padding(top = 2.dp).size(13.dp),
                )
                Spacer(Modifier.width(5.dp))
                Text(
                    text = buildAnnotatedString {
                        // the name in Unicode isolates (FSI ... PDI), so the paragraph's direction comes from
                        // the message, as on the plain chat row (an RTL message beside a Latin name)
                        append("\u2068")
                        withStyle(SpanStyle(color = spectatorGreen, fontWeight = FontWeight.Bold)) { append(entry.username) }
                        append("\u2069: ")
                        append(entry.message)
                    },
                    color = BabPalette.TextPrimary,
                    fontSize = 13.sp,
                    style = LocalTextStyle.current.copy(textDirection = TextDirection.Content),
                    modifier = Modifier.weight(1f).clearAndSetSemantics {},
                )
            }
        } else if (entry.type == "chat" && entry.username != null) {
            val nameColor = when {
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
                Text(
                    entry.message,
                    color = BabPalette.TextPrimary,
                    fontSize = 13.sp,
                    style = LocalTextStyle.current.copy(textDirection = TextDirection.Content),
                    modifier = Modifier.weight(1f),
                )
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
