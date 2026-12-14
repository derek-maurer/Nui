package com.morphdev.OpenNativeUI

import android.content.Intent
import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import com.morphdev.OpenNativeUI.ui.LocalNuiColors
import java.io.File

@Composable
fun AttachmentPreviewDialog(
    model: NuiViewModel,
    name: String,
    fileId: String,
    onDismiss: () -> Unit,
) {
    val colors = LocalNuiColors.current
    val context = LocalContext.current
    var bytes by remember(fileId) { mutableStateOf<ByteArray?>(null) }
    var loading by remember(fileId) { mutableStateOf(true) }

    LaunchedEffect(fileId) {
        model.downloadAttachment(fileId) { result ->
            bytes = result
            loading = false
        }
    }

    val image = remember(bytes) {
        bytes?.let { BitmapFactory.decodeByteArray(it, 0, it.size) }
    }
    val isImage = image != null || name.substringAfterLast('.', "").lowercase() in setOf(
        "png", "jpg", "jpeg", "gif", "webp", "heic",
    )

    AlertDialog(
        onDismissRequest = onDismiss,
        title = {
            Text(name, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
        },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = 480.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                when {
                    loading -> Text("Loading attachment…", color = colors.textMuted)
                    image != null -> Image(
                        bitmap = image.asImageBitmap(),
                        contentDescription = name,
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(10.dp)),
                        contentScale = ContentScale.Fit,
                    )
                    else -> {
                        Icon(
                            Icons.Rounded.Description,
                            contentDescription = null,
                            modifier = Modifier.size(48.dp),
                            tint = colors.accentText,
                        )
                        Text(
                            if (isImage) {
                                "This image could not be previewed."
                            } else {
                                "Document attachment"
                            },
                            color = colors.textMuted,
                        )
                        if (bytes != null) {
                            Text(
                                "${bytes!!.size / 1024} KB",
                                fontSize = 12.sp,
                                color = colors.textFaint,
                            )
                        }
                    }
                }
            }
        },
        confirmButton = {
            if (bytes != null) {
                TextButton(
                    onClick = {
                        val safeName = name.ifBlank { "attachment" }
                        val directory = File(context.cacheDir, "attachments").apply { mkdirs() }
                        val file = File(directory, safeName)
                        file.writeBytes(bytes!!)
                        val uri = FileProvider.getUriForFile(
                            context,
                            "${context.packageName}.fileprovider",
                            file,
                        )
                        val intent = Intent(Intent.ACTION_SEND).apply {
                            type = context.contentResolver.getType(uri)
                                ?: "application/octet-stream"
                            putExtra(Intent.EXTRA_STREAM, uri)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        context.startActivity(
                            Intent.createChooser(intent, "Share attachment"),
                        )
                    },
                ) { Text("Share") }
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("Close") }
        },
    )
}
