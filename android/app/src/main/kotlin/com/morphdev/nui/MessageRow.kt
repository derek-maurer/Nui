package com.morphdev.nui

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Build
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material.icons.rounded.Error
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Public
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material3.IconButton
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.NorthEast
import androidx.compose.material.icons.rounded.Photo
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import com.morphdev.nui.core.backends.openwebui.ChatMessage
import com.morphdev.nui.core.backends.openwebui.MessageAttachment
import com.morphdev.nui.core.backends.openwebui.SocketStatus
import com.morphdev.nui.core.backends.openwebui.friendlyToolStatusText
import com.morphdev.nui.core.chat.Citation
import com.morphdev.nui.core.chat.CitationParser
import com.morphdev.nui.core.media.ChatMediaExtractor
import com.morphdev.nui.ui.LocalNuiColors
import com.morphdev.nui.ui.LocalNuiToast
import com.morphdev.nui.ui.NuiMarkdown
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonElement
import androidx.compose.ui.res.stringResource
import kotlin.math.sin
import com.morphdev.nui.ui.nuiPointer

@Composable
internal fun MessageRow(
    message: ChatMessage,
    isSpeaking: Boolean,
    onRead: () -> Unit,
    onRetry: (() -> Unit)? = null,
    onInfo: (() -> Unit)? = null,
    onAttachment: ((MessageAttachment) -> Unit)? = null,
    loadAttachment: (suspend (String) -> ByteArray?)? = null,
) {
    val colors = LocalNuiColors.current
    if (message.role == "user") {
        BoxWithConstraints(modifier = Modifier.fillMaxWidth()) {
            val maxBubble = maxWidth * 0.86f
            val displayAttachments = message.attachments.ifEmpty {
                message.attachmentNames.mapIndexed { index, name ->
                    MessageAttachment(
                        id = message.files.getOrNull(index) ?: "legacy-$index",
                        name = name,
                        mimeType = mimeTypeForName(name),
                    )
                }
            }
            val imageAttachments = displayAttachments.filter { it.isImage }
            val fileAttachments = displayAttachments.filterNot { it.isImage }
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.End,
            ) {
                Column(
                    modifier = Modifier.widthIn(max = maxBubble),
                    horizontalAlignment = Alignment.End,
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    imageAttachments.forEachIndexed { imageIndex, attachment ->
                        TranscriptAttachmentImage(
                            attachment = attachment,
                            imageDataUrl = message.imageDataUrls.getOrNull(imageIndex),
                            loadAttachment = loadAttachment,
                            onClick = { onAttachment?.invoke(attachment) },
                        )
                    }
                    fileAttachments.forEach { attachment ->
                        Surface(
                            color = colors.surfaceMuted,
                            shape = RoundedCornerShape(16.dp),
                        ) {
                            Row(
                                modifier = Modifier
                                    .then(
                                        if (onAttachment != null) {
                                            Modifier.nuiPointer().clickable(role = Role.Button) {
                                                onAttachment(attachment)
                                            }
                                        } else {
                                            Modifier
                                        },
                                    )
                                    .padding(horizontal = 14.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Icon(
                                    Icons.Rounded.Description,
                                    contentDescription = null,
                                    modifier = Modifier.size(15.dp),
                                    tint = colors.accentText,
                                )
                                Spacer(Modifier.width(8.dp))
                                Text(
                                    attachment.name,
                                    fontSize = 13.sp,
                                    color = colors.text,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                    if (message.content.isNotBlank()) {
                        Surface(
                            color = colors.surfaceMuted,
                            shape = RoundedCornerShape(16.dp),
                        ) {
                            Text(
                                message.content,
                                modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                                fontSize = 15.sp,
                                lineHeight = 21.sp,
                                color = colors.text,
                            )
                        }
                    }
                }
            }
        }
        return
    }

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        val reasoning = message.reasoning
        if (!reasoning.isNullOrBlank()) {
            ReasoningBlock(
                messageId = message.id,
                reasoning = reasoning,
                isThinking = !message.done && message.content.isBlank(),
                isComplete = message.done,
            )
        }
        val status = message.statusHistory.lastOrNull()?.takeUnless { it.hidden }
        if (status != null) {
            AssistantStatusRow(status)
        }
        if (message.content.isBlank()) {
            if (!message.done && status?.done != false && reasoning.isNullOrBlank()) {
                ThinkingIndicator()
            }
        } else {
            val citations = remember(message.sources) {
                CitationParser.flatten(message.sources)
            }
            NuiMarkdown(
                message.content,
                citations = citations,
                rendersCitations = true,
            )
            if (message.done) {
                val mediaPreviews = remember(message.content) {
                    ChatMediaExtractor.previews(message.content)
                }
                if (mediaPreviews.isNotEmpty()) {
                    ChatMediaPreviews(
                        previews = mediaPreviews,
                        modifier = Modifier.padding(top = 4.dp),
                    )
                }
            }
        }
        MessageSources(message.sources)
        if (message.content.isNotBlank() || (message.done && onRetry != null)) {
            val clipboard = LocalClipboardManager.current
            val toast = LocalNuiToast.current
            val copiedMessage = stringResource(R.string.nui_copied_to_clipboard)
            val copyMessageLabel = stringResource(R.string.nui_copy_message)
            Row(
                modifier = Modifier.padding(top = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (onRetry != null) {
                    MessageActionIcon(
                        icon = Icons.Rounded.Refresh,
                        contentDescription = stringResource(R.string.nui_retry),
                        onClick = onRetry,
                    )
                }
                if (message.content.isNotBlank()) {
                    MessageActionIcon(
                        icon = if (isSpeaking) Icons.Rounded.Stop else Icons.Rounded.PlayArrow,
                        contentDescription = stringResource(
                            if (isSpeaking) R.string.nui_stop else R.string.nui_read_aloud,
                        ),
                        onClick = onRead,
                        active = isSpeaking,
                    )
                    MessageActionIcon(
                        icon = Icons.Rounded.ContentCopy,
                        contentDescription = copyMessageLabel,
                        onClick = {
                            clipboard.setText(AnnotatedString(message.content))
                            toast.show(copiedMessage)
                        },
                    )
                }
                if (onInfo != null) {
                    MessageActionIcon(
                        icon = Icons.Rounded.Info,
                        contentDescription = "Message info",
                        onClick = onInfo,
                    )
                }
            }
        }
    }
}

@Composable
private fun TranscriptAttachmentImage(
    attachment: MessageAttachment,
    imageDataUrl: String?,
    loadAttachment: (suspend (String) -> ByteArray?)?,
    onClick: () -> Unit,
) {
    val colors = LocalNuiColors.current
    val image by produceState<ImageBitmap?>(
        initialValue = null,
        attachment.id,
        imageDataUrl,
    ) {
        value = withContext(Dispatchers.Default) {
            val bytes = decodeImageDataUrl(imageDataUrl)
                ?: loadAttachment?.invoke(attachment.id)
            bytes?.let { decodeAttachmentThumbnail(it, 1_024) }
        }
    }
    val shape = RoundedCornerShape(14.dp)
    Box(
        modifier = Modifier
            .clip(shape)
            .nuiPointer().clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = "Open image ${attachment.name}" },
        contentAlignment = Alignment.Center,
    ) {
        val bitmap = image
        if (bitmap != null) {
            val ratio = bitmap.width.toFloat() / bitmap.height.coerceAtLeast(1)
            val maxWidth = 232f
            val maxHeight = 340f
            val width = if (ratio >= maxWidth / maxHeight) maxWidth else maxHeight * ratio
            Image(
                bitmap = bitmap,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier
                    .width(width.dp)
                    .height((width / ratio).dp),
            )
        } else {
            Box(
                modifier = Modifier
                    .width(176.dp)
                    .height(116.dp)
                    .background(colors.text.copy(alpha = 0.06f)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    Icons.Rounded.Photo,
                    contentDescription = null,
                    modifier = Modifier.size(24.dp),
                    tint = colors.textMuted,
                )
            }
        }
    }
}

private fun decodeImageDataUrl(value: String?): ByteArray? {
    if (value.isNullOrBlank()) return null
    val comma = value.indexOf(',')
    if (comma < 0 || !value.substring(0, comma).contains("base64")) return null
    return runCatching {
        android.util.Base64.decode(value.substring(comma + 1), android.util.Base64.DEFAULT)
    }.getOrNull()
}

private fun mimeTypeForName(name: String): String =
    when (name.substringAfterLast('.', "").lowercase()) {
        "png" -> "image/png"
        "jpg", "jpeg" -> "image/jpeg"
        "gif" -> "image/gif"
        "webp" -> "image/webp"
        "heic", "heif" -> "image/heic"
        else -> "application/octet-stream"
    }

@Composable
private fun ThinkingIndicator(
    modifier: Modifier = Modifier,
    dotSize: Dp = 7.dp,
    spacing: Dp = 4.dp,
    lift: Dp = 6.dp,
) {
    val colors = LocalNuiColors.current
    val label = stringResource(R.string.nui_thinking)
    val transition = rememberInfiniteTransition(label = "thinking-dots")
    val cycle by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 1_100, easing = LinearEasing),
        ),
        label = "thinking-cycle",
    )
    // The reference loader loops every 33 frames at 30 fps; the right dot
    // lifts first and the middle/left dots follow four to five frames later.
    val phases = listOf(9f / 33f, 4f / 33f, 0f)
    val active = 25f / 33f
    Row(
        modifier = modifier
            .height(dotSize + lift)
            .semantics { contentDescription = label },
        verticalAlignment = Alignment.Bottom,
        horizontalArrangement = Arrangement.spacedBy(spacing),
    ) {
        phases.forEachIndexed { index, phase ->
            val elapsed = ((cycle - phase) + 1f) % 1f
            val bounce = if (elapsed < active) {
                sin(Math.PI * elapsed / active).toFloat()
            } else {
                0f
            }
            Box(
                modifier = Modifier
                    .size(dotSize)
                    .offset(y = -lift * bounce)
                    .background(
                        colors.textMuted.copy(alpha = 0.92f - 0.2f * index),
                        CircleShape,
                    ),
            )
        }
    }
}

@Composable
private fun ShimmerLabel(
    text: String,
    fontSize: TextUnit,
    isActive: Boolean,
    maxLines: Int = Int.MAX_VALUE,
) {
    val colors = LocalNuiColors.current
    if (!isActive) {
        Text(
            text,
            fontSize = fontSize,
            color = colors.textMuted,
            maxLines = maxLines,
            overflow = TextOverflow.Ellipsis,
        )
        return
    }

    var width by remember { mutableStateOf(1f) }
    val transition = rememberInfiniteTransition(label = "status-shimmer")
    val progress by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 1_400, easing = LinearEasing),
        ),
        label = "status-shimmer-progress",
    )
    val brush = Brush.linearGradient(
        colors = listOf(colors.textMuted, colors.text, colors.textMuted),
        start = Offset(-width * 0.4f + progress * width * 1.4f, 0f),
        end = Offset(progress * width * 1.4f, 0f),
    )
    Text(
        text,
        modifier = Modifier.onSizeChanged {
            width = it.width.toFloat().coerceAtLeast(1f)
        },
        style = TextStyle(
            fontSize = fontSize,
            brush = brush,
        ),
        maxLines = maxLines,
        overflow = TextOverflow.Ellipsis,
    )
}

@Composable
private fun ThinkingShimmerLabel(
    isActive: Boolean,
    isComplete: Boolean,
) {
    ShimmerLabel(
        text = stringResource(
            if (isComplete) R.string.nui_thought_process else R.string.nui_reasoning,
        ),
        fontSize = 11.sp,
        isActive = isActive,
    )
}

@Composable
private fun AssistantStatusRow(status: SocketStatus) {
    val colors = LocalNuiColors.current
    val text = friendlyToolStatusText(status.description)
    val icon = when {
        status.error -> Icons.Rounded.Error
        status.done -> Icons.Rounded.CheckCircle
        status.action?.contains("search", ignoreCase = true) == true ->
            Icons.Rounded.Public
        status.action == "tool" -> Icons.Rounded.Build
        else -> Icons.Rounded.Info
    }
    val tint = when {
        status.error -> colors.danger
        status.done -> colors.accentText
        else -> colors.textMuted
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 1.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Icon(
            icon,
            contentDescription = null,
            modifier = Modifier.size(14.dp),
            tint = tint,
        )
        Box(modifier = Modifier.weight(1f)) {
            if (status.error) {
                Text(
                    text,
                    fontSize = 14.sp,
                    color = colors.danger,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            } else {
                ShimmerLabel(
                    text = text,
                    fontSize = 14.sp,
                    isActive = !status.done,
                    maxLines = 1,
                )
            }
        }
    }
}

@Composable
private fun ReasoningBlock(
    messageId: String,
    reasoning: String,
    isThinking: Boolean,
    isComplete: Boolean,
) {
    val colors = LocalNuiColors.current
    var open by remember(messageId) { mutableStateOf(false) }

    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(
            modifier = Modifier
                .clip(RoundedCornerShape(8.dp))
                .nuiPointer().clickable { open = !open }
                .padding(vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (!isComplete) {
                ThinkingIndicator(
                    modifier = Modifier.padding(end = 6.dp),
                    dotSize = 5.dp,
                    spacing = 3.dp,
                    lift = 4.dp,
                )
            }
            ThinkingShimmerLabel(isActive = isThinking, isComplete = isComplete)
            Spacer(Modifier.width(4.dp))
            Icon(
                if (open) Icons.Rounded.KeyboardArrowDown else Icons.Rounded.KeyboardArrowRight,
                contentDescription = null,
                modifier = Modifier.size(14.dp),
                tint = colors.textFaint,
            )
        }
        if (open) {
            Text(
                reasoning,
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.surfaceMuted)
                    .padding(vertical = 8.dp),
                fontSize = 12.sp,
                lineHeight = 18.sp,
                color = colors.textMuted,
            )
        }
    }
}

@Composable
private fun MessageActionIcon(
    icon: ImageVector,
    contentDescription: String,
    onClick: () -> Unit,
    active: Boolean = false,
) {
    val colors = LocalNuiColors.current
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val fill = Brush.verticalGradient(
        if (active) {
            listOf(
                colors.accent.copy(alpha = 0.30f),
                colors.accent.copy(alpha = 0.14f),
            )
        } else {
            listOf(
                colors.text.copy(alpha = 0.11f),
                colors.text.copy(alpha = 0.04f),
            )
        },
    )
    val edge = Brush.verticalGradient(
        listOf(
            Color.White.copy(alpha = if (active) 0.34f else 0.20f),
            if (active) colors.accent.copy(alpha = 0.45f) else colors.border,
        ),
    )
    Box(
        modifier = Modifier
            .size(34.dp)
            .graphicsLayer { alpha = if (pressed) 0.65f else 1f }
            .shadow(
                elevation = if (active) 2.dp else 1.dp,
                shape = CircleShape,
                clip = false,
                ambientColor = Color.Black.copy(alpha = 0.35f),
                spotColor = Color.Black.copy(alpha = 0.35f),
            )
            .clip(CircleShape)
            .background(fill, CircleShape)
            .border(0.75.dp, edge, CircleShape)
            .nuiPointer().clickable(
                interactionSource = interaction,
                indication = null,
                role = androidx.compose.ui.semantics.Role.Button,
                onClick = onClick,
            )
            .semantics { this.contentDescription = contentDescription },
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            icon,
            contentDescription = null,
            modifier = Modifier.size(15.dp),
            tint = if (active) colors.accentText else colors.textMuted,
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun MessageSources(sources: JsonElement?) {
    val citations = remember(sources) { CitationParser.flatten(sources) }
    if (citations.isEmpty()) return

    val colors = LocalNuiColors.current
    val uriHandler = LocalUriHandler.current
    var open by remember { mutableStateOf(false) }

    Row(
        modifier = Modifier
            .padding(top = 10.dp, bottom = 6.dp)
            .clip(RoundedCornerShape(999.dp))
            .background(colors.text.copy(alpha = 0.06f))
            .nuiPointer().clickable { open = true }
            .padding(horizontal = 12.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(stringResource(R.string.nui_sources),
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            color = colors.text,
        )
        Spacer(Modifier.width(8.dp))
        citations.take(3).forEach { citation ->
            Favicon(citation, 16.dp)
            Spacer(Modifier.width(2.dp))
        }
        Spacer(Modifier.width(4.dp))
        Text(
            citations.size.toString(),
            fontSize = 11.sp,
            color = colors.textMuted,
        )
    }

    if (open) {
        ModalBottomSheet(
            onDismissRequest = { open = false },
            containerColor = colors.surface,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(horizontal = 16.dp)
                    .padding(bottom = 16.dp),
            ) {
                Text(stringResource(R.string.nui_sources),
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                    color = colors.text,
                )
                Spacer(Modifier.height(8.dp))
                Column(
                    modifier = Modifier
                        .heightIn(max = 420.dp)
                        .verticalScroll(rememberScrollState()),
                ) {
                    citations.forEach { citation ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .nuiPointer().clickable {
                                    open = false
                                    uriHandler.openUri(citation.url)
                                }
                                .padding(vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Favicon(citation, 26.dp)
                            Spacer(Modifier.width(12.dp))
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    citation.title,
                                    fontSize = 14.sp,
                                    color = colors.text,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    citation.domain,
                                    fontSize = 11.sp,
                                    color = colors.textMuted,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            Spacer(Modifier.width(8.dp))
                            Icon(
                                Icons.Rounded.NorthEast,
                                contentDescription = null,
                                modifier = Modifier.size(14.dp),
                                tint = colors.textFaint,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun Favicon(citation: Citation, size: Dp) {
    AsyncImage(
        model = citation.faviconUrl,
        contentDescription = null,
        contentScale = ContentScale.Crop,
        modifier = Modifier
            .size(size)
            .clip(CircleShape)
            .background(LocalNuiColors.current.surfaceMuted),
    )
}
