package com.babonline.android.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.unit.dp
import com.babonline.android.model.Card
import com.babonline.android.model.Rank
import com.babonline.android.model.Suit
import com.babonline.android.table.PlayingCardView
import com.babonline.android.theme.BabMotion
import com.babonline.android.ui.auth.AuthVignetteBackground
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Animated BAB Online boot splash: radial felt vignette + 4-color Aces fan + logo settle.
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
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .fillMaxSize()
            .alpha(overallAlpha.value),
    ) {
        AuthVignetteBackground()
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            Box(contentAlignment = Alignment.Center, modifier = Modifier.size(220.dp, 140.dp)) {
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
            BundledAssetImage(
                assetPath = "images/logo.png",
                contentDescription = "BAB Online",
                modifier = Modifier
                    .width(240.dp)
                    .aspectRatio(723f / 337f)
                    .alpha(logoAlpha.value),
            )
        }
    }
}
