package com.morphdev.nui.ui

// Legacy Canvas fallback and API 33+ shader dispatch. The shader, simulation
// and renderer in the sibling DotScope files are ported from OpenCode for
// Android (anomalyco/opencode-android), MIT License. Copyright (c) 2026 Anomaly.
// See THIRD_PARTY_NOTICES.md.

import android.os.Build
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.isActive
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

private const val TWO_PI = 6.2831855f

private fun amplifyScopeLevel(raw: Float): Float =
    min(1f, max(0f, sqrt(max(0f, raw)) * 1.35f))

private fun smoothStep(edge0: Float, edge1: Float, x: Float): Float {
    if (edge1 <= edge0) return if (x >= edge1) 1f else 0f
    val t = ((x - edge0) / (edge1 - edge0)).coerceIn(0f, 1f)
    return t * t * (3f - 2f * t)
}

/**
 * Dot-matrix oscilloscope matching the Apple `DotScopeView`. On Android 13+
 * this uses OpenCode Android's 240 Hz simulation and AGSL dot/glow shader; on
 * older devices it falls back to the Canvas renderer below.
 */
@Composable
fun DotMatrixScope(
    youLevel: Float,
    agentLevel: Float,
    modifier: Modifier = Modifier,
    useAgentPalette: Boolean = true,
    active: Boolean = true,
    leadingInset: Dp = 0.dp,
    trailingInset: Dp = 0.dp,
    levelSource: (() -> Float)? = null,
) {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        ShaderDotMatrixScope(
            youLevel = youLevel,
            agentLevel = agentLevel,
            modifier = modifier,
            useAgentPalette = useAgentPalette,
            active = active,
            leadingInset = leadingInset,
            trailingInset = trailingInset,
            levelSource = levelSource,
        )
        return
    }
    if (levelSource != null) {
        var legacyLevel by remember { mutableFloatStateOf(0f) }
        LaunchedEffect(levelSource, active) {
            if (!active) {
                legacyLevel = 0f
                return@LaunchedEffect
            }
            while (isActive) {
                withFrameNanos { legacyLevel = levelSource().coerceIn(0f, 1f) }
            }
        }
        LegacyDotMatrixScope(
            youLevel = legacyLevel,
            agentLevel = legacyLevel * 0.85f,
            modifier = modifier,
            useAgentPalette = false,
            active = active,
            leadingInset = leadingInset,
            trailingInset = trailingInset,
        )
    } else {
        LegacyDotMatrixScope(
            youLevel = youLevel,
            agentLevel = agentLevel,
            modifier = modifier,
            useAgentPalette = useAgentPalette,
            active = active,
            leadingInset = leadingInset,
            trailingInset = trailingInset,
        )
    }
}

@Composable
internal fun LegacyDotMatrixScope(
    youLevel: Float,
    agentLevel: Float,
    modifier: Modifier = Modifier,
    useAgentPalette: Boolean = true,
    active: Boolean = true,
    leadingInset: Dp = 0.dp,
    trailingInset: Dp = 0.dp,
) {
    val reduceMotion = rememberReduceMotion()
    val dark = isSystemInDarkTheme()
    val you by animateFloatAsState(
        targetValue = if (active) amplifyScopeLevel(youLevel) else 0f,
        animationSpec = tween(durationMillis = if (reduceMotion) 0 else 90),
        label = "dotScopeYou",
    )
    val agent by animateFloatAsState(
        targetValue = if (active) amplifyScopeLevel(agentLevel) else 0f,
        animationSpec = tween(durationMillis = if (reduceMotion) 0 else 90),
        label = "dotScopeAgent",
    )
    val transition = rememberInfiniteTransition(label = "dotScopeTime")
    val animatedPhase by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 12_000, easing = LinearEasing),
            repeatMode = RepeatMode.Restart,
        ),
        label = "dotScopePhase",
    )
    val phase = if (reduceMotion || !active) 0.18f else animatedPhase

    val warm = if (dark) Color(0.86f, 0.83f, 0.77f) else Color(0.62f, 0.53f, 0.40f)
    val warmCore = if (dark) Color(0.98f, 0.96f, 0.92f) else Color(0.47f, 0.38f, 0.26f)
    val cool = if (dark) Color(0.70f, 0.75f, 0.84f) else Color(0.40f, 0.47f, 0.58f)
    val coolCore = if (dark) Color(0.92f, 0.95f, 1.0f) else Color(0.24f, 0.31f, 0.43f)
    val agentBase = if (useAgentPalette) cool else warm
    val agentCore = if (useAgentPalette) coolCore else warmCore
    val unlitBase = if (dark) 0.06f else 0.075f

    Canvas(
        modifier = modifier
            .fillMaxSize()
            .clearAndSetSemantics {},
    ) {
        val pitch = 4.dp.toPx()
        val left = leadingInset.toPx()
        val right = size.width - trailingInset.toPx()
        val openWidth = right - left
        if (openWidth < pitch) return@Canvas
        val cols = max(1, (openWidth / pitch).toInt())
        val fitRows = max(5, (size.height / pitch).toInt() - 1)
        val rows = if (fitRows % 2 == 0) fitRows - 1 else fitRows
        val originX = left + (openWidth - cols * pitch) / 2f
        val originY = (size.height - rows * pitch) / 2f
        val centerY = originY + rows * pitch / 2f
        // Feather the ends across a generous span so the field melts into the
        // controls instead of ending at a visible edge.
        val edgeFade = (openWidth * 0.13f).coerceIn(16.dp.toPx(), 28.dp.toPx())

        for (column in 0 until cols) {
            val px = originX + (column + 0.5f) * pitch
            val x = ((column + 0.5f) / cols).coerceIn(0f, 1f)
            val edge = smoothStep(0f, edgeFade, px - left) *
                smoothStep(0f, edgeFade, right - px)
            if (edge <= 0f) continue

            val trailWindow = pitch * 0.95f
            for (row in 0 until rows) {
                val py = originY + (row + 0.5f) * pitch
                val yn = ((row + 0.5f) / rows - 0.5f) * 2f
                val unlit = unlitBase *
                    (1f - 0.7f * smoothStep(0.35f, 0.95f, abs(yn))) *
                    (if (active) 1f else 0.55f) * edge

                var youLight = 0f
                var agentLight = 0f
                for (ghost in 0 until 3) {
                    val lag = ghost * 0.006f
                    val fade = when (ghost) {
                        0 -> 1f
                        1 -> 0.45f
                        else -> 0.2f
                    }
                    val youY = trace(you, x, phase - lag, 0.1f, 1.7f)
                    val agentY = trace(agent, x, phase - lag, 2.4f, 0.6f)
                    val dyYou = abs(py - (centerY + youY * size.height * 0.32f))
                    val dyAgent = abs(py - (centerY + agentY * size.height * 0.32f))
                    youLight = max(
                        youLight,
                        fade * exp(-(dyYou / trailWindow).pow(2)) * (0.35f + 0.65f * you),
                    )
                    agentLight = max(
                        agentLight,
                        fade * exp(-(dyAgent / trailWindow).pow(2)) * (0.35f + 0.65f * agent),
                    )
                }
                val total = max(youLight, agentLight)
                if (total > 0.045f) {
                    val fresh = total.coerceIn(0f, 1f)
                    val base = if (youLight >= agentLight) warm else agentBase
                    val core = if (youLight >= agentLight) warmCore else agentCore
                    val color = lerp(base, core, fresh * 0.8f)
                    val alpha = ((0.28f + 0.72f * fresh) * edge).coerceIn(0f, 1f)
                    val radius = pitch * (0.20f + 0.20f * sqrt(fresh))
                    drawCircle(
                        color = color.copy(alpha = alpha),
                        radius = radius,
                        center = Offset(px, py),
                    )
                } else if (unlit > 0.004f) {
                    val base = if (x < 0.5f || !useAgentPalette) warm else agentBase
                    drawCircle(
                        color = base.copy(alpha = unlit),
                        radius = pitch * 0.11f,
                        center = Offset(px, py),
                    )
                }
            }
        }
    }
}

private fun trace(amp: Float, x: Float, phase: Float, phaseOffset: Float, phase2: Float): Float {
    val t = phase * TWO_PI
    val carrier = sin(x * 9f + t * 2f + phaseOffset) * 0.08f
    val voice = (
        sin(x * 6.2f + t * 5f + phaseOffset) * 0.58f +
            sin(x * 11.4f - t * 7f + phase2) * 0.26f
        ) * amp * 0.62f
    return (carrier + voice).coerceIn(-0.9f, 0.9f)
}
