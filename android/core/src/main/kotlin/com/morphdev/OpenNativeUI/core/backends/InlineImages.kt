package com.morphdev.OpenNativeUI.core.backends

import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatAttachment
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** OpenAI-compatible multimodal content for the latest user images. */
fun openAIContent(content: String, imageDataUrls: List<String>): JsonElement {
    if (imageDataUrls.isEmpty()) return JsonPrimitive(content)
    return buildJsonArray {
        if (content.isNotEmpty()) {
            add(
                buildJsonObject {
                    put("type", "text")
                    put("text", content)
                },
            )
        }
        imageDataUrls.forEach { dataUrl ->
            add(
                buildJsonObject {
                    put("type", "image_url")
                    put(
                        "image_url",
                        buildJsonObject { put("url", dataUrl) },
                    )
                },
            )
        }
    }
}

fun dataUrlBase64(dataUrl: String): String {
    val marker = ";base64,"
    val index = dataUrl.indexOf(marker)
    return if (index >= 0) dataUrl.substring(index + marker.length) else dataUrl
}

fun ChatAttachment.imageDataUrl(): String {
    val encoded = java.util.Base64.getEncoder().encodeToString(bytes)
    return "data:$mimeType;base64,$encoded"
}
