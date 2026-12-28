package com.morphdev.nui

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import com.morphdev.nui.core.voice.DictationGesture
import com.morphdev.nui.core.voice.DictationGestureTarget
import com.morphdev.nui.ui.LocalNuiColors

@Stable
class DictationHoldState {
    var isPressed by mutableStateOf(false)
    var finishing by mutableStateOf(false)
    var target by mutableStateOf<DictationGestureTarget?>(null)
    var baseText by mutableStateOf("")
    var suppressMicRelease by mutableStateOf(false)
    var micCenterInRoot by mutableStateOf<Offset?>(null)
    var composerOriginInRoot by mutableStateOf<Offset?>(null)
    var dragTranslation by mutableStateOf(Offset.Zero)
    var confirmingTarget by mutableStateOf<DictationGestureTarget?>(null)

    fun resetVisuals() {
        target = null
    }

    fun reset() {
        resetVisuals()
        confirmingTarget = null
        dragTranslation = Offset.Zero
        isPressed = false
        finishing = false
        suppressMicRelease = false
        baseText = ""
    }

    /**
     * Resolves the finger translation against the floating Send and
     * Send & speak buttons above the composer. Pointer translation is in
     * pixels; the shared button offsets are in dp.
     */
    fun targetAt(translation: Offset, density: Float): DictationGestureTarget? {
        val scale = if (density > 0f) density else 1f
        return DictationGesture.buttonTarget(
            dx = translation.x / scale,
            dy = translation.y / scale,
            previous = target,
        )
    }
}

@Composable
fun DictationEqualizer(
    modifier: Modifier = Modifier,
    active: Boolean = true,
) {
    val colors = LocalNuiColors.current
    Row(
        modifier = modifier.height(14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        for (index in 0 until 5) {
            val transition = rememberInfiniteTransition(label = "eq$index")
            val height by transition.animateFloat(
                initialValue = 4f,
                targetValue = if (active) 13f else 4f,
                animationSpec = infiniteRepeatable(
                    animation = tween(
                        durationMillis = 520,
                        delayMillis = index * 70,
                        easing = LinearEasing,
                    ),
                    repeatMode = RepeatMode.Reverse,
                ),
                label = "eqBar$index",
            )
            Box(
                modifier = Modifier
                    .width(2.dp)
                    .height(height.dp)
                    .clip(RoundedCornerShape(1.dp))
                    .background(colors.accent.copy(alpha = if (active) 1f else 0.4f)),
            )
        }
    }
}
