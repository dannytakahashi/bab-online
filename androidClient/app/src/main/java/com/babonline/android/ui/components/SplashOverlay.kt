package com.babonline.android.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.unit.dp
import com.babonline.android.model.Card
import com.babonline.android.model.Rank
import com.babonline.android.model.Suit
import com.babonline.android.table.PlayingCardView
import com.babonline.android.theme.BabMotion
import com.babonline.android.ui.auth.AuthPageFrame
import com.babonline.android.ui.auth.AuthPlaque
import com.babonline.android.ui.auth.AuthVignetteBackground
import com.babonline.android.ui.auth.LOGO_LABEL
import com.babonline.android.ui.auth.authPagePadding
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Animated BAB Online boot splash: radial felt vignette + 4-color Aces fan + the logo plaque,
 * which settles where the sign-in shows it (also when already signed in).
 */
@Composable
fun BabSplashOverlay(
    onFinished: () -> Unit,
) {
    val fanProgress = remember { Animatable(0f) }
    val logoAlpha = remember { Animatable(0f) }
    val overallAlpha = remember { Animatable(1f) }

    val aces = remember {
        listOf(
            Card(Suit.SPADES, Rank.ACE) to -24f,
            Card(Suit.HEARTS, Rank.ACE) to -8f,
            Card(Suit.DIAMONDS, Rank.ACE) to 8f,
            Card(Suit.CLUBS, Rank.ACE) to 24f,
        )
    }

    LaunchedEffect(Unit) {
        launch {
            delay(100L)
            fanProgress.animateTo(1f, tween(460, easing = BabMotion.EmphasizedEasing))
        }
        launch {
            delay(450L)
            logoAlpha.animateTo(1f, tween(380, easing = BabMotion.EmphasizedEasing))
        }
        delay(1050L)
        overallAlpha.animateTo(0f, tween(300))
        onFinished()
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .alpha(overallAlpha.value)
            // one picture for TalkBack over the whole screen: the cards and what is under it are not read
            .clearAndSetSemantics {
                contentDescription = LOGO_LABEL
                role = Role.Image
            },
    ) {
        AuthVignetteBackground()
        AuthPageFrame { page ->
            val fanTop = page.top + page.plaqueHeight + FAN_GAP
            // a short page has less room for the hand
            val fanScale = ((page.height - fanTop) / FAN_HEIGHT).coerceIn(0f, 1f)
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .offset(y = fanTop.dp)
                    .graphicsLayer {
                        scaleX = fanScale
                        scaleY = fanScale
                        transformOrigin = TransformOrigin(0.5f, 0f)
                    }
                    .requiredSize(220.dp, FAN_HEIGHT.dp),
            ) {
                aces.forEachIndexed { idx, (card, targetAngle) ->
                    val angle = targetAngle * fanProgress.value
                    val offsetX = ((idx - 1.5f) * 28f * fanProgress.value).dp
                    PlayingCardView(
                        card = card,
                        cornerRadius = 8.dp,
                        elevation = 8.dp,
                        modifier = Modifier
                            .offset(x = offsetX)
                            .rotate(angle)
                            .size(76.dp, 110.dp),
                    )
                }
            }
            // laid out as the sign-in's, so the hand-off moves nothing; the fading layer is
            // the whole page's, as the plaque's own would cut off its shadow
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer { alpha = logoAlpha.value }
                    .authPagePadding(page),
            ) {
                AuthPlaque(
                    page,
                    Modifier.graphicsLayer {
                        scaleX = 0.94f + 0.06f * logoAlpha.value
                        scaleY = scaleX
                    },
                )
            }
        }
    }
}

private const val FAN_HEIGHT = 140f
private const val FAN_GAP = 20f
