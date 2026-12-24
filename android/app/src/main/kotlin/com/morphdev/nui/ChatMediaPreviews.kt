package com.morphdev.nui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Photo
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.SubcomposeAsyncImage
import coil.compose.SubcomposeAsyncImageContent
import com.morphdev.nui.core.media.ChatMediaPreview
import com.morphdev.nui.ui.LocalNuiColors
import com.morphdev.nui.ui.nuiPointer

/**
 * Native rich-media cards under an assistant reply: direct images open in the
 * browser, YouTube links show a thumbnail with a play button.
 */
@Composable
internal fun ChatMediaPreviews(
    previews: List<ChatMediaPreview>,
    modifier: Modifier = Modifier,
) {
    if (previews.isEmpty()) return
    val uriHandler = LocalUriHandler.current
    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        previews.forEach { preview ->
            when (preview.kind) {
                ChatMediaPreview.Kind.Image -> ImageMediaCard(
                    preview = preview,
                    onOpen = { uriHandler.openUri(preview.url) },
                )
                ChatMediaPreview.Kind.YouTube -> YouTubeMediaCard(
                    preview = preview,
                    onOpen = { uriHandler.openUri(preview.url) },
                )
            }
        }
    }
}

@Composable
private fun ImageMediaCard(
    preview: ChatMediaPreview,
    onOpen: () -> Unit,
) {
    val colors = LocalNuiColors.current
    val shape = RoundedCornerShape(14.dp)
    val label = preview.title
        ?.takeIf { it.isNotBlank() }
        ?.let { "Image: $it" }
        ?: "Open image"
    Surface(
        color = colors.surfaceMuted,
        shape = shape,
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .nuiPointer().clickable(role = Role.Button, onClickLabel = label, onClick = onOpen)
            .semantics(mergeDescendants = true) {
                contentDescription = label
            }
            .testTag("chat.media.image"),
    ) {
        SubcomposeAsyncImage(
            model = preview.imageUrl,
            contentDescription = null,
            contentScale = ContentScale.Fit,
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 140.dp, max = 340.dp),
            loading = { MediaLoading() },
            success = { SubcomposeAsyncImageContent() },
            error = { MediaUnavailable() },
        )
    }
}

@Composable
private fun YouTubeMediaCard(
    preview: ChatMediaPreview,
    onOpen: () -> Unit,
) {
    val colors = LocalNuiColors.current
    val shape = RoundedCornerShape(14.dp)
    val title = preview.title?.takeIf { it.isNotBlank() } ?: "YouTube video"
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .aspectRatio(16f / 9f)
            .nuiPointer().clickable(role = Role.Button, onClickLabel = "Play $title", onClick = onOpen)
            .semantics(mergeDescendants = true) {
                contentDescription = "Play $title"
            }
            .testTag("chat.media.youTube"),
    ) {
        SubcomposeAsyncImage(
            model = preview.imageUrl,
            contentDescription = null,
            contentScale = ContentScale.Crop,
            modifier = Modifier.matchParentSize(),
            loading = { MediaLoading(dark = true) },
            success = { SubcomposeAsyncImageContent() },
            error = {
                Box(
                    modifier = Modifier
                        .matchParentSize()
                        .background(Color.Black.copy(alpha = 0.35f)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        Icons.Rounded.PlayArrow,
                        contentDescription = null,
                        tint = Color.White.copy(alpha = 0.8f),
                        modifier = Modifier.size(34.dp),
                    )
                }
            },
        )
        Box(
            modifier = Modifier
                .matchParentSize()
                .background(
                    Brush.verticalGradient(
                        colors = listOf(
                            Color.Transparent,
                            Color.Black.copy(alpha = 0.72f),
                        ),
                    ),
                ),
        )
        Box(
            modifier = Modifier
                .align(Alignment.Center)
                .size(54.dp)
                .background(Color.White.copy(alpha = 0.94f), CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                Icons.Rounded.PlayArrow,
                contentDescription = null,
                tint = Color.Black,
                modifier = Modifier
                    .size(32.dp)
                    .padding(start = 2.dp),
            )
        }
        Column(
            modifier = Modifier
                .align(Alignment.BottomStart)
                .padding(horizontal = 14.dp, vertical = 12.dp),
        ) {
            Text(
                title,
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                "YouTube",
                fontSize = 11.sp,
                fontWeight = FontWeight.Medium,
                color = Color.White.copy(alpha = 0.82f),
            )
        }
        Box(
            modifier = Modifier
                .matchParentSize()
                .border(1.dp, colors.border, shape),
        )
    }
}

@Composable
private fun MediaLoading(dark: Boolean = false) {
    val colors = LocalNuiColors.current
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(160.dp),
        contentAlignment = Alignment.Center,
    ) {
        CircularProgressIndicator(
            modifier = Modifier.size(20.dp),
            strokeWidth = 2.dp,
            color = if (dark) Color.White else colors.textMuted,
        )
    }
}

@Composable
private fun MediaUnavailable() {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(120.dp),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            Icons.Rounded.Photo,
            contentDescription = null,
            tint = colors.textMuted,
            modifier = Modifier.size(20.dp),
        )
        Spacer(Modifier.width(8.dp))
        Text(
            "Image unavailable",
            fontSize = 12.sp,
            color = colors.textMuted,
        )
    }
}
