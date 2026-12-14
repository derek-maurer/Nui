package com.morphdev.OpenNativeUI.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/**
 * iOS-style vertical rubber-band overscroll for Compose scrollables.
 *
 * Android's native overscroll is a stretch/glow; the native Apple clients bounce
 * the content past the edge and spring it back. This tracks the unconsumed
 * drag at either edge, translates the content with resistance, and settles it
 * on release.
 */
@Stable
class BounceState internal constructor(
    private val maxOffsetPx: Float,
) {
    internal var offset by mutableFloatStateOf(0f)
        private set

    private val animation = Animatable(0f)
    private var settleJob: Job? = null

    internal fun drag(delta: Float) {
        settleJob?.cancel()
        settleJob = null
        offset = (offset + delta * 0.38f).coerceIn(-maxOffsetPx, maxOffsetPx)
    }

    internal fun settle(scope: CoroutineScope) {
        if (offset == 0f || settleJob?.isActive == true) return
        settleJob = scope.launch {
            animation.snapTo(offset)
            animation.animateTo(
                targetValue = 0f,
                animationSpec = spring(
                    dampingRatio = Spring.DampingRatioMediumBouncy,
                    stiffness = Spring.StiffnessMediumLow,
                ),
            ) {
                offset = value
            }
        }
    }
}

@Composable
fun rememberBounceState(): BounceState {
    val density = LocalDensity.current
    return remember(density) {
        BounceState(maxOffsetPx = with(density) { 140.dp.toPx() })
    }
}

@Composable
fun Modifier.iosVerticalBounce(
    state: BounceState,
    canScrollUp: () -> Boolean,
    canScrollDown: () -> Boolean,
): Modifier {
    val scope = rememberCoroutineScope()
    val connection = remember(state, scope) {
        BounceConnection(state, canScrollUp, canScrollDown, scope)
    }
    return this
        .nestedScroll(connection)
        .graphicsLayer { translationY = state.offset }
}

@Composable
fun Modifier.iosVerticalBounce(state: BounceState, listState: LazyListState): Modifier =
    iosVerticalBounce(
        state = state,
        canScrollUp = { listState.canScrollBackward },
        canScrollDown = { listState.canScrollForward },
    )

@Composable
fun Modifier.iosVerticalBounce(state: BounceState, scrollState: ScrollState): Modifier =
    iosVerticalBounce(
        state = state,
        canScrollUp = { scrollState.value > 0 },
        canScrollDown = { scrollState.value < scrollState.maxValue },
    )

private class BounceConnection(
    private val state: BounceState,
    private val canScrollUp: () -> Boolean,
    private val canScrollDown: () -> Boolean,
    private val scope: CoroutineScope,
) : NestedScrollConnection {
    override fun onPostScroll(
        consumed: Offset,
        available: Offset,
        source: NestedScrollSource,
    ): Offset {
        if (source != NestedScrollSource.Drag || available.y == 0f) return Offset.Zero
        val delta = when {
            available.y > 0f && !canScrollUp() -> available.y
            available.y < 0f && !canScrollDown() -> available.y
            else -> 0f
        }
        if (delta == 0f) return Offset.Zero
        state.drag(delta)
        // Observe the overscroll but never consume it. Consuming here could
        // starve the list when its can-scroll flags are one frame stale while
        // streaming content is being appended, making the transcript feel
        // locked.
        return Offset.Zero
    }

    override suspend fun onPreFling(available: Velocity): Velocity {
        state.settle(scope)
        return Velocity.Zero
    }

    override suspend fun onPostFling(consumed: Velocity, available: Velocity): Velocity {
        state.settle(scope)
        return Velocity.Zero
    }
}
