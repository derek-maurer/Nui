package com.morphdev.nui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.OpenInFull
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.morphdev.nui.core.backends.openwebui.SocketAskUserOption
import com.morphdev.nui.core.backends.openwebui.buildAskUserAnswers
import com.morphdev.nui.ui.LocalNuiColors
import com.morphdev.nui.ui.NuiContentMaxWidth
import com.morphdev.nui.ui.NuiHairline
import com.morphdev.nui.voice.AndroidAudioCapture
import com.morphdev.nui.voice.AndroidAudioPlayback
import com.morphdev.nui.voice.RealtimeCallController
import com.morphdev.nui.ui.nuiPointer

/**
 * Hosts one Realtime call for the current chat and renders the RN-style dock
 * over the conversation. The call keeps running while minimized under the
 * header; the normal composer returns so the user can type or review a
 * decision.
 */
@Composable
fun RealtimeDockHost(
    model: NuiViewModel,
    onDockHeight: (Int) -> Unit,
    bottomOffset: Int = 0,
) {
    if (model.voiceDemoMode?.startsWith("realtime") == true) {
        RealtimeDemoDock(model, onDockHeight, bottomOffset)
        return
    }
    if (!model.isRealtimeCallActive) return
    val session = remember(model.showRealtimeCall, model.realtimeGeneration) {
        if (model.showRealtimeCall) model.makeRealtimeSession() else null
    }
    if (session == null) {
        androidx.compose.runtime.LaunchedEffect(Unit) {
            model.closeRealtimeCall()
        }
        return
    }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val controller = remember(session.channel) {
        RealtimeCallController(
            channel = session.channel,
            capture = AndroidAudioCapture(context),
            playback = AndroidAudioPlayback(),
            messages = model.messages,
            sink = session.sink,
            turnRunner = session.turnRunner,
            decisions = session.decisions,
            modelId = session.modelId,
            scope = scope,
            cuePlayer = model.voiceCuePlayer,
        )
    }
    DisposableEffect(controller) {
        controller.onStateChange = { status, muted ->
            VoiceSessionService.update(context, status, muted)
            if (status == "Call ended" || status == "Call disconnected") {
                VoiceSessionService.stop(context)
            }
        }
        VoiceSessionBridge.onToggleMute = { controller.toggleMute() }
        VoiceSessionBridge.onEnd = { model.stopVoiceSession() }
        controller.start()
        onDispose { controller.destroy() }
    }

    val colors = LocalNuiColors.current
    val density = LocalDensity.current
    val approval = controller.approval ||
        session.decisions.pendingApproval != null ||
        session.decisions.pendingAskUser != null

    Box(modifier = Modifier.fillMaxSize()) {
        if (model.realtimeMinimized) {
            RealtimeMinimizedPill(
                status = realtimeStatusLabel(controller, approval),
                onRestore = { model.toggleRealtimeMinimize(false) },
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .padding(horizontal = 16.dp, vertical = 8.dp),
            )
        } else {
            Box(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .widthIn(max = NuiContentMaxWidth)
                    .fillMaxWidth()
                    .onSizeChanged { onDockHeight(it.height) },
            ) {
                VoiceDock(
                    status = realtimeStatusLabel(controller, approval),
                    caption = if (controller.speaking) {
                        "Tap the field to interrupt"
                    } else {
                        null
                    },
                    muted = controller.muted,
                    level = if (controller.speaking) {
                        controller.outputLevel
                    } else {
                        controller.inputLevel
                    },
                    listening = realtimeListening(controller, approval),
                    speaking = controller.speaking,
                    error = controller.error,
                    onMute = { controller.toggleMute() },
                    onInterrupt = { controller.interruptAndTruncate() },
                    onRetry = {
                        model.restartRealtimeCall()
                    },
                    onStop = { model.closeRealtimeCall() },
                    onStopTurn = if (controller.working && !controller.speaking) {
                        { controller.stopAssistantTurn() }
                    } else {
                        null
                    },
                    footer = {
                        if (controller.error != null) {
                            RealtimeBanner(
                                text = controller.error!!,
                                color = colors.danger,
                                background = colors.danger.copy(alpha = 0.14f),
                            )
                        } else if (controller.warning != null) {
                            RealtimeBanner(
                                text = controller.warning!!,
                                color = colors.text,
                                background = colors.accent.copy(alpha = 0.12f),
                            )
                        }
                        if (approval && controller.error == null) {
                            Surface(
                                color = colors.accent.copy(alpha = 0.16f),
                                shape = RoundedCornerShape(16.dp),
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .nuiPointer().clickable {
                                        model.toggleRealtimeMinimize(true)
                                    }
                                    .semantics {
                                        contentDescription =
                                            "Open chat to review the approval"
                                    }
                                    .testTag("realtime.approvalBanner"),
                            ) {
                                Column(
                                    modifier = Modifier.padding(
                                        horizontal = 16.dp,
                                        vertical = 12.dp,
                                    ),
                                    verticalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    Text(
                                        "Approve the tool or answer the question in chat. The call stays connected.",
                                        fontSize = 13.sp,
                                        color = colors.text,
                                    )
                                    Text(
                                        "Open chat",
                                        fontSize = 12.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        color = colors.accent,
                                    )
                                }
                            }
                        }
                    },
                )
            }
        }
        if (model.realtimeMinimized) {
            Column(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp)
                    .padding(
                        bottom = with(density) { bottomOffset.toDp() } + 8.dp,
                    ),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                session.decisions.pendingApproval?.let { pending ->
                    ApprovalCard(
                        approval = pending,
                        onAllow = { session.decisions.resolveApproval(true) },
                        onDeny = { session.decisions.resolveApproval(false) },
                    )
                }
                session.decisions.pendingAskUser?.let { prompt ->
                    RealtimeAskUserCard(
                        prompt = prompt,
                        onAnswer = { session.decisions.answerAskUser(it) },
                    )
                }
            }
        }
    }
}

@Composable
private fun RealtimeAskUserCard(
    prompt: com.morphdev.nui.core.backends.openwebui.SocketAskUser,
    onAnswer: (kotlinx.serialization.json.JsonElement) -> Unit,
) {
    val selections = remember(prompt) { mutableStateMapOf<String, SocketAskUserOption>() }
    val others = remember(prompt) { mutableStateMapOf<String, String>() }
    AskUserCard(
        prompt = prompt,
        selections = selections,
        otherAnswers = others,
        onSelect = { id, option ->
            selections[id] = option
            others.remove(id)
        },
        onOther = { id, value ->
            others[id] = value
            selections.remove(id)
        },
        onSubmit = {
            onAnswer(buildAskUserAnswers(prompt, selections, others))
        },
        onCancel = {
            onAnswer(
                buildAskUserAnswers(
                    prompt = prompt,
                    selections = emptyMap(),
                    others = emptyMap(),
                    cancelled = true,
                ),
            )
        },
    )
}

@Composable
private fun RealtimeDemoDock(
    model: NuiViewModel,
    onDockHeight: (Int) -> Unit,
    bottomOffset: Int,
) {
    val colors = LocalNuiColors.current
    val status = when {
        model.voiceDemoApproval -> "Review the approval in chat"
        model.voiceDemoSpeaking -> "Speaking"
        model.voiceDemoWorking -> "Thinking…"
        model.voiceDemoMuted -> "Microphone muted"
        else -> "Listening"
    }
    Box(modifier = Modifier.fillMaxSize()) {
        if (model.voiceDemoMinimized) {
            RealtimeMinimizedPill(
                status = status,
                onRestore = { model.toggleVoiceDemoMinimize(false) },
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .padding(horizontal = 16.dp, vertical = 8.dp),
            )
        } else {
            Box(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .widthIn(max = NuiContentMaxWidth)
                    .fillMaxWidth()
                    .onSizeChanged { onDockHeight(it.height) },
            ) {
                VoiceDock(
                    status = status,
                    caption = if (model.voiceDemoSpeaking) {
                        "Tap the field to interrupt"
                    } else {
                        null
                    },
                    muted = model.voiceDemoMuted,
                    level = model.voiceDemoLevel,
                    listening = !model.voiceDemoSpeaking &&
                        !model.voiceDemoWorking &&
                        !model.voiceDemoApproval &&
                        !model.voiceDemoMuted,
                    speaking = model.voiceDemoSpeaking,
                    error = null,
                    onMute = { model.toggleVoiceDemoMute() },
                    onInterrupt = { model.interruptVoiceDemo() },
                    onRetry = { model.retryVoiceDemo() },
                    onStop = { model.stopVoiceDemo() },
                    onStopTurn = if (model.voiceDemoWorking && !model.voiceDemoSpeaking) {
                        { model.interruptVoiceDemo() }
                    } else {
                        null
                    },
                    footer = {
                        if (model.voiceDemoApproval) {
                            Surface(
                                color = colors.accent.copy(alpha = 0.16f),
                                shape = RoundedCornerShape(16.dp),
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .nuiPointer().clickable {
                                        model.toggleVoiceDemoMinimize(true)
                                    }
                                    .testTag("realtime.approvalBanner"),
                            ) {
                                Column(
                                    modifier = Modifier.padding(
                                        horizontal = 16.dp,
                                        vertical = 12.dp,
                                    ),
                                    verticalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    Text(
                                        "Approve the tool or answer the question in chat. The call stays connected.",
                                        fontSize = 13.sp,
                                        color = colors.text,
                                    )
                                    Text(
                                        "Open chat",
                                        fontSize = 12.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        color = colors.accent,
                                    )
                                }
                            }
                        }
                    },
                )
            }
        }
    }
}

@Composable
private fun RealtimeBanner(
    text: String,
    color: Color,
    background: Color,
) {
    Surface(
        color = background,
        shape = RoundedCornerShape(16.dp),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Text(
            text,
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
            fontSize = 13.sp,
            color = color,
        )
    }
}

@Composable
private fun RealtimeMinimizedPill(
    status: String,
    onRestore: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = LocalNuiColors.current
    Surface(
        color = colors.surface,
        shape = CircleShape,
        border = androidx.compose.foundation.BorderStroke(NuiHairline, colors.border),
        modifier = modifier
            .nuiPointer().clickable(onClick = onRestore)
            .semantics {
                contentDescription = "Return to the realtime call. $status"
            }
            .testTag("realtime.minimizedPill"),
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                modifier = Modifier
                    .size(7.dp)
                    .background(Color(0xFF10B981), CircleShape),
            )
            Spacer(Modifier.width(8.dp))
            Text(
                "Realtime call · $status",
                fontSize = 12.sp,
                fontWeight = FontWeight.Medium,
                color = colors.text,
            )
            Spacer(Modifier.width(8.dp))
            Box(
                modifier = Modifier
                    .size(24.dp)
                    .clip(CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                androidx.compose.material3.Icon(
                    Icons.Rounded.OpenInFull,
                    contentDescription = null,
                    tint = colors.textMuted,
                    modifier = Modifier.size(14.dp),
                )
            }
        }
    }
}

private fun realtimeListening(
    controller: RealtimeCallController,
    approval: Boolean,
): Boolean =
    controller.isActive &&
        !controller.speaking &&
        !controller.working &&
        !approval &&
        !controller.muted &&
        controller.error == null

private fun realtimeStatusLabel(
    controller: RealtimeCallController,
    approval: Boolean,
): String = when {
    controller.error != null -> "Call disconnected"
    controller.isStarting -> "Connecting…"
    approval -> "Review the approval in chat"
    controller.speaking -> "Speaking"
    controller.working -> controller.progress ?: "Thinking…"
    controller.muted -> "Microphone muted"
    else -> "Listening"
}
