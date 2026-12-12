package com.babonline.android.ui.game

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.Headphones
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.MicOff
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.babonline.android.store.SameRoomNotice
import com.babonline.android.store.VoicePeerUi
import com.babonline.android.store.VoiceUiState
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import com.babonline.android.ui.components.SameRoomNoticePill
import com.babonline.android.voice.SameRoomText
import kotlin.math.roundToInt

/**
 * Circular mic button matching iOS `VoiceMuteButton`:
 * - Tap toggles self-mute (or retries mic permission if denied)
 * - Long-press opens `VoicePanelSheet` WITHOUT toggling mute
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun VoiceMuteButton(
    voice: VoiceUiState,
    onToggleMute: () -> Unit,
    onLongPressOpenPanel: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val haptic = LocalHapticFeedback.current
    val bg = when {
        voice.isFocusLost -> BabPalette.Warning.copy(alpha = 0.25f)
        voice.isListenOnly -> BabPalette.Surface2
        voice.isSelfMuted -> BabPalette.DangerSolid
        else -> BabPalette.Surface2
    }
    val ring = when {
        voice.isFocusLost -> BabPalette.Warning
        voice.isSelfSpeaking -> BabPalette.Success
        voice.isSelfMuted && !voice.isListenOnly -> BabPalette.DangerSolid
        else -> BabPalette.LineStrong
    }
    val icon = when {
        voice.isListenOnly -> Icons.Default.Headphones
        voice.isSelfMuted -> Icons.Default.MicOff
        else -> Icons.Default.Mic
    }
    val contentDesc = when {
        voice.isFocusLost -> "Voice paused by another audio app. Tap to resume voice."
        voice.isListenOnly -> "Listening only (hold for voice panel)"
        voice.isSelfMuted -> "Unmute microphone (hold for voice panel)"
        else -> "Mute microphone (hold for voice panel)"
    }

    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier
            .size(44.dp)
            .clip(CircleShape)
            .background(bg)
            .border(if (voice.isSelfSpeaking) 2.5.dp else 1.dp, ring, CircleShape)
            .combinedClickable(
                onClick = {
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    onToggleMute()
                },
                onLongClick = {
                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                    onLongPressOpenPanel()
                },
            ),
    ) {
        Icon(
            imageVector = icon,
            contentDescription = contentDesc,
            tint = BabPalette.TextPrimary,
            modifier = Modifier.size(20.dp),
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun VoicePanelSheet(
    voice: VoiceUiState,
    onDismiss: () -> Unit,
    onToggleSelfMute: () -> Unit,
    onResumeAudioFocus: () -> Unit = onToggleSelfMute,
    onTogglePeerMute: (String) -> Unit,
    onSetPeerVolume: (String, Float) -> Unit,
    onToggleSameRoom: (String) -> Unit = {},
    sameRoomNotice: SameRoomNotice? = null,
    onSameRoomAction: (id: Long, actionIndex: Int) -> Unit = { _, _ -> },
) {
    val players = voice.peers.filterNot { it.isSpectator }
    val spectators = voice.peers.filter { it.isSpectator }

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
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.fillMaxWidth(),
            ) {
                Text("Voice Chat", style = MaterialTheme.typography.titleLarge, color = BabPalette.TextPrimary, modifier = Modifier.weight(1f))
                TextButton(onClick = onDismiss) { Text("Done", color = BabPalette.Primary, fontWeight = FontWeight.SemiBold) }
            }

            // The sheet is its own window above the app's overlays: while it is open, Same room's pill shows here
            // (MainActivity hides the overlay copy; the notice's timer still runs there).
            if (sameRoomNotice != null) {
                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                    SameRoomNoticePill(
                        notice = sameRoomNotice,
                        onAction = { index -> onSameRoomAction(sameRoomNotice.id, index) },
                    )
                }
            }

            // Self row
            Surface(
                color = BabPalette.Surface2,
                shape = RoundedCornerShape(BabRadius.md),
                modifier = Modifier.fillMaxWidth(),
            ) {
                Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                        SpeakingDot(active = voice.isSelfSpeaking)
                        Spacer(Modifier.width(10.dp))
                        Text("You", color = BabPalette.TextPrimary, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                        IconButton(onClick = onToggleSelfMute) {
                            Icon(
                                imageVector = when {
                                    voice.isListenOnly -> Icons.Default.Headphones
                                    voice.isSelfMuted -> Icons.Default.MicOff
                                    else -> Icons.Default.Mic
                                },
                                contentDescription = "Toggle microphone",
                                tint = if (voice.isSelfMuted && !voice.isListenOnly) BabPalette.DangerText else BabPalette.TextPrimary,
                            )
                        }
                    }
                    when {
                        voice.isFocusLost -> {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                Text(
                                    "Voice paused because another app is playing audio.",
                                    color = BabPalette.Warning,
                                    fontSize = 12.sp,
                                    modifier = Modifier.weight(1f),
                                )
                                TextButton(onClick = onResumeAudioFocus) {
                                    Text("Resume", color = BabPalette.Primary, fontWeight = FontWeight.SemiBold)
                                }
                            }
                        }
                        voice.isListenOnly -> Text(
                            "No mic access — you can still listen. To talk, allow the microphone for BAB Online in Settings.",
                            color = BabPalette.TextSecondary,
                            fontSize = 12.sp,
                        )
                        voice.isSelfMuted -> Text(
                            "Muted — nothing is sent, even if your phone shows the mic indicator.",
                            color = BabPalette.TextDim,
                            fontSize = 12.sp,
                        )
                    }
                }
            }

            if (voice.peers.isEmpty()) {
                Text(
                    "No other players in voice right now.",
                    color = BabPalette.TextDim,
                    fontSize = 13.sp,
                    modifier = Modifier.padding(vertical = 12.dp),
                )
            } else {
                LazyColumn(
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.heightIn(max = 360.dp),
                ) {
                    items(players, key = { it.socketId }) { peer ->
                        VoicePeerRow(
                            peer = peer,
                            onToggleMute = { onTogglePeerMute(peer.username) },
                            onVolumeChange = { onSetPeerVolume(peer.username, it) },
                            onToggleSameRoom = { onToggleSameRoom(peer.username) },
                        )
                    }
                    if (spectators.isNotEmpty()) {
                        item {
                            Text(
                                "WATCHING",
                                color = BabPalette.TextDim,
                                fontSize = 11.sp,
                                fontWeight = FontWeight.Bold,
                                modifier = Modifier.padding(top = 8.dp),
                            )
                        }
                        items(spectators, key = { it.socketId }) { peer ->
                            VoicePeerRow(
                                peer = peer,
                                onToggleMute = { onTogglePeerMute(peer.username) },
                                onVolumeChange = { onSetPeerVolume(peer.username, it) },
                                onToggleSameRoom = { onToggleSameRoom(peer.username) },
                            )
                        }
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
        }
    }
}

/**
 * One person in the voice panel: speaking dot, name, "(watching)" and "Same room" tags, the per-person mute and
 * (once the server answered for this room, for a name it knows) the Same room toggle, then the volume slider.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun VoicePeerRow(
    peer: VoicePeerUi,
    onToggleMute: () -> Unit,
    onVolumeChange: (Float) -> Unit,
    onToggleSameRoom: () -> Unit = {},
) {
    Surface(
        color = BabPalette.Surface2,
        shape = RoundedCornerShape(BabRadius.md),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                SpeakingDot(active = peer.isSpeaking)
                Spacer(Modifier.width(10.dp))
                Column(modifier = Modifier.weight(1f)) {
                    // a flow row: on a phone a long name pushes the tags to the next line whole, never one letter a line
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        itemVerticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            peer.username,
                            color = BabPalette.TextPrimary,
                            fontWeight = FontWeight.Medium,
                            modifier = Modifier.testTag("voicePeerName.${peer.username}"),
                        )
                        if (peer.isSpectator) {
                            Text(
                                "(watching)",
                                color = BabPalette.TextDim,
                                fontSize = 12.sp,
                                maxLines = 1,
                                softWrap = false,
                                modifier = Modifier.testTag("voiceWatchingTag.${peer.username}"),
                            )
                        }
                        if (peer.isSameRoom) {
                            Text(
                                SameRoomText.BUTTON,
                                color = BabPalette.TeamA,
                                fontSize = 12.sp,
                                maxLines = 1,
                                softWrap = false,
                                modifier = Modifier.testTag("voiceSameRoomTag.${peer.username}"),
                            )
                        }
                    }
                    if (peer.isUnavailable) {
                        Text("voice unavailable", color = BabPalette.Warning, fontSize = 12.sp, fontStyle = FontStyle.Italic)
                    }
                    if (peer.isSameRoom && peer.sameRoomCapable == false) {
                        Text(
                            SameRoomText.oldClient(peer.username),
                            color = BabPalette.Warning,
                            fontSize = 12.sp,
                            modifier = Modifier.testTag("voiceSameRoomOldClient.${peer.username}"),
                        )
                    }
                }
                IconButton(enabled = !peer.isUnavailable, onClick = onToggleMute) {
                    Icon(
                        imageVector = if (peer.isMuted) Icons.AutoMirrored.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp,
                        contentDescription = if (peer.isMuted) "Unmute ${peer.username}" else "Mute ${peer.username}",
                        tint = if (peer.isMuted) BabPalette.DangerText else BabPalette.TextPrimary,
                    )
                }
                if (peer.sameRoomButton) {
                    val on = peer.isSameRoom
                    IconButton(
                        onClick = onToggleSameRoom,
                        modifier = Modifier
                            .testTag("voiceSameRoom.${peer.username}")
                            .semantics {
                                selected = on
                                stateDescription = if (on) "On" else "Off"
                            },
                    ) {
                        Icon(
                            imageVector = if (on) Icons.Filled.Home else Icons.Outlined.Home,
                            contentDescription = SameRoomText.label(peer.username),
                            tint = if (on) BabPalette.TeamA else BabPalette.TextPrimary,
                        )
                    }
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Slider(
                    value = peer.volume,
                    onValueChange = { raw ->
                        val stepped = (raw * 20f).roundToInt() / 20f
                        onVolumeChange(stepped)
                    },
                    enabled = !peer.isUnavailable,
                    valueRange = 0f..2f,
                    colors = SliderDefaults.colors(thumbColor = BabPalette.TeamA, activeTrackColor = BabPalette.TeamA),
                    modifier = Modifier.weight(1f),
                )
                Text(
                    text = "${(peer.volume * 100).roundToInt()}%",
                    color = BabPalette.TextSecondary,
                    fontSize = 12.sp,
                    modifier = Modifier.width(42.dp),
                )
            }
        }
    }
}

@Composable
private fun SpeakingDot(active: Boolean) {
    Box(
        modifier = Modifier
            .size(10.dp)
            .clip(CircleShape)
            .background(if (active) BabPalette.Success else BabPalette.Surface3),
    )
}
