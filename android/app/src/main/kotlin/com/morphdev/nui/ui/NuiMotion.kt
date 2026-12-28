package com.morphdev.nui.ui

import android.animation.ValueAnimator
import android.os.Build
import android.provider.Settings
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.IntSize

/** Mirrors Apple's `NuiMotion.composerMorph`: gentle spring or quick fade. */
fun nuiMorphSpec(reduceMotion: Boolean): FiniteAnimationSpec<Float> =
    if (reduceMotion) {
        tween(durationMillis = 120)
    } else {
        spring(
            dampingRatio = 0.82f,
            stiffness = 220f,
            visibilityThreshold = 0.001f,
        )
    }

fun nuiMorphSizeSpec(reduceMotion: Boolean): FiniteAnimationSpec<IntSize> =
    if (reduceMotion) {
        tween(durationMillis = 120)
    } else {
        spring(
            dampingRatio = 0.82f,
            stiffness = 220f,
            visibilityThreshold = IntSize(1, 1),
        )
    }

/** Faster composer morph for press-and-hold dictation activation. */
fun nuiHoldMorphSizeSpec(reduceMotion: Boolean): FiniteAnimationSpec<IntSize> =
    if (reduceMotion) {
        tween(durationMillis = 100)
    } else {
        spring(
            dampingRatio = 0.90f,
            stiffness = 900f,
            visibilityThreshold = IntSize(1, 1),
        )
    }

val NuiFieldBloomSpec: FiniteAnimationSpec<Float> = spring(
    dampingRatio = 0.80f,
    stiffness = 220f,
    visibilityThreshold = 0.001f,
)

val NuiStatusSettleSpec: FiniteAnimationSpec<Float> = spring(
    dampingRatio = 0.86f,
    stiffness = 430f,
    visibilityThreshold = 0.001f,
)

@Composable
fun rememberReduceMotion(): Boolean {
    val context = LocalContext.current
    return remember(context) {
        val scale = Settings.Global.getFloat(
            context.contentResolver,
            Settings.Global.ANIMATOR_DURATION_SCALE,
            1f,
        )
        scale == 0f ||
            (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                !ValueAnimator.areAnimatorsEnabled())
    }
}
