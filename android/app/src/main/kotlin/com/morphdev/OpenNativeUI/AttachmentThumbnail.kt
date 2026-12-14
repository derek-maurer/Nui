package com.morphdev.OpenNativeUI

import android.graphics.BitmapFactory
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatAttachment
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Decodes a bounded image thumbnail for the composer attachment chip. */
@Composable
fun rememberAttachmentThumbnail(
    attachment: ChatAttachment,
    maxEdge: Int = 96,
): ImageBitmap? {
    val thumbnail by produceState<ImageBitmap?>(
        initialValue = null,
        key1 = attachment.id,
    ) {
        if (!attachment.isImage) return@produceState
        value = withContext(Dispatchers.Default) {
            decodeAttachmentThumbnail(attachment.bytes, maxEdge)
        }
    }
    return thumbnail
}

internal fun decodeAttachmentThumbnail(
    bytes: ByteArray,
    maxEdge: Int,
): ImageBitmap? {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null

    var sampleSize = 1
    val longestEdge = maxOf(bounds.outWidth, bounds.outHeight)
    while (longestEdge / (sampleSize * 2) >= maxEdge) {
        sampleSize *= 2
    }

    val options = BitmapFactory.Options().apply { inSampleSize = sampleSize }
    val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        ?: return null
    return bitmap.asImageBitmap()
}
