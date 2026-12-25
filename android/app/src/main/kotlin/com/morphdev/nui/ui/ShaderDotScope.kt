package com.morphdev.nui.ui

// Ported from OpenCode for Android (anomalyco/opencode-android), MIT License.
// Copyright (c) 2026 Anomaly. See THIRD_PARTY_NOTICES.md.

import android.annotation.SuppressLint
import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.ColorSpace
import android.graphics.RuntimeShader
import android.graphics.Shader
import android.util.Half
import androidx.annotation.RequiresApi
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.core.graphics.createBitmap
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

internal object DotScopePalette {
    data class Pearl(
        val you: FloatArray,
        val youCore: FloatArray,
        val agent: FloatArray,
        val agentCore: FloatArray,
    )

    fun pearlPalette(dark: Boolean): Pearl = if (dark) {
        Pearl(
            floatArrayOf(0.86f, 0.83f, 0.77f, 1f),
            floatArrayOf(0.98f, 0.96f, 0.92f, 1f),
            floatArrayOf(0.70f, 0.75f, 0.84f, 1f),
            floatArrayOf(0.92f, 0.95f, 1.0f, 1f),
        )
    } else {
        Pearl(
            floatArrayOf(0.62f, 0.53f, 0.40f, 1f),
            floatArrayOf(0.47f, 0.38f, 0.26f, 1f),
            floatArrayOf(0.40f, 0.47f, 0.58f, 1f),
            floatArrayOf(0.24f, 0.31f, 0.43f, 1f),
        )
    }
}

@RequiresApi(33)
internal class DotScopeRenderer private constructor() {
    private var simulation = DotScopeSimulation()
    private var lastFrame: Double? = null
    private val frameMutex = Mutex()
    private var clockGeneration = 0L
    private var simulatedGeneration = -1L
    private var insets: ScopeVector2? = null

    var leadingInset = 0f
    var trailingInset = 0f
    var youLevel = 0f
    var agentLevel = 0f
    var useAgentPalette = false
    var active = true
    var levelSource: (() -> Float)? = null
    var isDark = true
    var isStill = false

    private var lastHeard = Double.NEGATIVE_INFINITY

    @Volatile
    var isQuiet = false
        private set

    private val shader = RuntimeShader(DotScopeShaders.dotScopeFragment)
    private var grid: DotScopeGrid? = null
    private var field = FloatArray(0)
    private var bitmap: Bitmap? = null
    private var publishedBitmap: Bitmap? = null
    private var pixels: ByteBuffer? = null

    var brush: ShaderBrush? = null
        private set

    fun resetClock() {
        clockGeneration++
    }

    private fun prepareGrid(pixelWidth: Int, pixelHeight: Int, scale: Float): DotScopeGrid? {
        if (pixelWidth < 1 || pixelHeight < 1 || scale <= 0f) return null
        val next = DotScopeGrid(
            pixelWidth = pixelWidth,
            pixelHeight = pixelHeight,
            scale = scale,
            requestedPitch = 3.5f,
        )
        if (next != grid) {
            grid = next
            field = FloatArray(max(1, next.count) * 4)
            val texture = createBitmap(
                width = next.columns,
                height = next.rows,
                config = Bitmap.Config.RGBA_F16,
                hasAlpha = true,
                colorSpace = ColorSpace.get(ColorSpace.Named.EXTENDED_SRGB),
            )
            bitmap = texture
            pixels = ByteBuffer.allocateDirect(next.columns * next.rows * 8).order(ByteOrder.nativeOrder())
        }
        return grid
    }

    private data class FrameState(
        val live: Float,
        val glow: ScopeVector2,
        val breath: Float,
        val insets: ScopeVector2?,
    )

    suspend fun render(nowSeconds: Double, pixelWidth: Int, pixelHeight: Int, scale: Float): Boolean {
        val levelSource = levelSource
        val you: Float
        val agent: Float
        if (levelSource != null) {
            val level = levelSource().coerceIn(0f, 1f)
            you = level
            agent = level * 0.85f
        } else {
            you = youLevel.coerceIn(0f, 1f)
            agent = agentLevel.coerceIn(0f, 1f)
        }
        val connected = active
        val isStill = isStill
        val isDark = isDark
        val target = ScopeVector2(leadingInset, trailingInset)
        val useAgentPalette = useAgentPalette
        val generation = clockGeneration
        return frameMutex.withLock {
            if (generation != clockGeneration) return@withLock false
            val grid = prepareGrid(pixelWidth, pixelHeight, scale) ?: return@withLock false
            val state = withContext(Dispatchers.Default) {
                if (simulatedGeneration != generation) {
                    lastFrame = null
                    simulatedGeneration = generation
                }
                simulate(
                    grid = grid,
                    nowSeconds = nowSeconds,
                    target = target,
                    you = you,
                    agent = agent,
                    connected = connected,
                    isStill = isStill,
                    levelSource = levelSource,
                    useAgentPalette = useAgentPalette,
                )
                pack(grid)
                FrameState(simulation.live, simulation.glow, simulation.breath, insets)
            }
            if (generation != clockGeneration) return@withLock false
            pixels?.let { bitmap?.copyPixelsFromBuffer(it) }
            if (bitmap !== publishedBitmap) {
                val input = BitmapShader(
                    checkNotNull(bitmap),
                    Shader.TileMode.CLAMP,
                    Shader.TileMode.CLAMP,
                ).apply { filterMode = BitmapShader.FILTER_MODE_NEAREST }
                shader.setInputBuffer("field", input)
                publishedBitmap = bitmap
            }
            setUniforms(grid, isDark, state, useAgentPalette)
            if (brush == null) brush = ShaderBrush(shader)
            true
        }
    }

    private fun simulate(
        grid: DotScopeGrid,
        nowSeconds: Double,
        target: ScopeVector2,
        you: Float,
        agent: Float,
        connected: Boolean,
        isStill: Boolean,
        levelSource: (() -> Float)?,
        useAgentPalette: Boolean,
    ) {
        if (isStill) {
            simulation = DotScopeSimulation.still(connected)
            isQuiet = true
            insets = target
            simulation.windowInsets = target
        } else {
            val rawElapsed = (nowSeconds - (lastFrame ?: nowSeconds)).coerceIn(0.0, 0.1)
            val elapsed = rawElapsed
            lastFrame = nowSeconds
            val eased = insets?.let {
                val k = min(1f, elapsed.toFloat() * 12)
                ScopeVector2(it.x + (target.x - it.x) * k, it.y + (target.y - it.y) * k)
            } ?: target
            insets = eased
            simulation.windowInsets = eased
            simulation.advance(
                elapsed,
                you = you,
                agent = if (useAgentPalette) agent else you,
                connected = connected,
            )
            val loudest = if (levelSource != null || !useAgentPalette) you else max(you, agent)
            if (loudest > QUIET_LEVEL) lastHeard = nowSeconds
            isQuiet = isQuiet(lastHeard = lastHeard, now = nowSeconds)
        }
        simulation.render(grid, field)
    }

    @SuppressLint("HalfFloat")
    private fun pack(grid: DotScopeGrid) {
        val buffer = pixels ?: return
        buffer.clear()
        val one = Half.toHalf(1f)
        for (n in 0 until grid.count) {
            val i = n * 4
            buffer.putShort(Half.toHalf(field[i]))
            buffer.putShort(Half.toHalf(field[i + 1]))
            buffer.putShort(Half.toHalf(field[i + 2]))
            buffer.putShort(one)
        }
        buffer.rewind()
    }

    private fun setUniforms(
        grid: DotScopeGrid,
        isDark: Boolean,
        state: FrameState,
        useAgentPalette: Boolean,
    ) {
        val palette = DotScopePalette.pearlPalette(isDark)
        val window = floatArrayOf(
            (state.insets ?: ScopeVector2(leadingInset, trailingInset)).x,
            24f,
            (state.insets ?: ScopeVector2(leadingInset, trailingInset)).y,
            0f,
        )
        val bar = floatArrayOf(0f, grid.width, 0f, 0f)
        val shape = floatArrayOf(grid.height / 2, 0f, 0f, 0f)
        val glow = state.glow
        shader.setFloatUniform("grid", grid.pitch, grid.columns.toFloat(), grid.rows.toFloat(), grid.scale)
        shader.setFloatUniform("origin", grid.originX, grid.originY, grid.width, grid.height)
        shader.setFloatUniform("state", state.live, if (isDark) 1f else 0f, 1f, 1f)
        shader.setFloatUniform("window", window[0], window[1], window[2], window[3])
        shader.setFloatUniform("glow", glow.x, glow.y, state.breath, state.live)
        shader.setFloatUniform("you", palette.you[0], palette.you[1], palette.you[2], palette.you[3])
        shader.setFloatUniform("youCore", palette.youCore[0], palette.youCore[1], palette.youCore[2], palette.youCore[3])
        val agent = if (useAgentPalette) palette.agent else palette.you
        val agentCore = if (useAgentPalette) palette.agentCore else palette.youCore
        shader.setFloatUniform("agent", agent[0], agent[1], agent[2], agent[3])
        shader.setFloatUniform("agentCore", agentCore[0], agentCore[1], agentCore[2], agentCore[3])
        shader.setFloatUniform("bar", bar[0], bar[1], bar[2], bar[3])
        shader.setFloatUniform("shape", shape[0], shape[1], shape[2], shape[3])
    }

    companion object {
        fun prepare() {
            if (prepared) return
            prepared = true
            Thread({ runCatching { RuntimeShader(DotScopeShaders.dotScopeFragment) } }).start()
        }

        @Volatile
        private var prepared = false

        const val QUIET_LEVEL = 0.02f
        const val QUIET_AFTER = 1.5

        fun isQuiet(lastHeard: Double, now: Double): Boolean = now - lastHeard > QUIET_AFTER
        fun drawsFrame(isQuiet: Boolean, frame: Long): Boolean = !isQuiet || frame % 2 == 0L

        fun make(): DotScopeRenderer? = runCatching { DotScopeRenderer() }.getOrNull()
    }
}

@RequiresApi(33)
@Composable
internal fun ShaderDotMatrixScope(
    youLevel: Float,
    agentLevel: Float,
    modifier: Modifier = Modifier,
    useAgentPalette: Boolean = true,
    active: Boolean = true,
    leadingInset: Dp = 0.dp,
    trailingInset: Dp = 0.dp,
    levelSource: (() -> Float)? = null,
) {
    val reduceMotion = rememberReduceMotion()
    val colors = LocalNuiColors.current
    val isDark = colors.background.luminance() < 0.5f
    val scope = remember { DotScopeRenderer.make() }
    if (scope == null) {
        LegacyDotMatrixScope(
            youLevel = youLevel,
            agentLevel = agentLevel,
            modifier = modifier,
            useAgentPalette = useAgentPalette,
            active = active,
            leadingInset = leadingInset,
            trailingInset = trailingInset,
        )
        return
    }
    LaunchedEffect(Unit) { DotScopeRenderer.prepare() }
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val density = LocalDensity.current.density
    var size by remember { mutableStateOf(IntSize.Zero) }
    var frame by remember { mutableIntStateOf(0) }
    val currentYou by rememberUpdatedState(youLevel)
    val currentAgent by rememberUpdatedState(agentLevel)
    val currentUseAgentPalette by rememberUpdatedState(useAgentPalette)
    val currentActive by rememberUpdatedState(active)
    val currentLeading by rememberUpdatedState(leadingInset)
    val currentTrailing by rememberUpdatedState(trailingInset)
    val currentLevelSource by rememberUpdatedState(levelSource)

    fun configure() {
        scope.isDark = isDark
        scope.isStill = reduceMotion
        scope.youLevel = currentYou
        scope.agentLevel = currentAgent
        scope.useAgentPalette = currentUseAgentPalette
        scope.active = currentActive
        scope.leadingInset = currentLeading.value
        scope.trailingInset = currentTrailing.value
        scope.levelSource = currentLevelSource
    }

    val isPaused = !lifecycle.isAtLeast(Lifecycle.State.RESUMED)
    LaunchedEffect(scope, isPaused, reduceMotion, size, density, isDark) {
        if (size.width <= 0 || size.height <= 0) return@LaunchedEffect
        if (isPaused) return@LaunchedEffect
        scope.resetClock()
        if (reduceMotion) {
            configure()
            if (scope.render(System.nanoTime() / 1e9, size.width, size.height, density)) frame++
            return@LaunchedEffect
        }
        var frames = 0L
        while (true) {
            val nanos = withFrameNanos { it }
            frames++
            if (!DotScopeRenderer.drawsFrame(scope.isQuiet, frames)) continue
            configure()
            if (scope.render(nanos / 1e9, size.width, size.height, density)) frame++
        }
    }

    Canvas(
        modifier
            .fillMaxSize()
            .onSizeChanged { size = it }
            .clearAndSetSemantics {},
    ) {
        @Suppress("UNUSED_EXPRESSION") frame
        val brush = scope.brush ?: return@Canvas
        drawRect(brush)
    }
}
