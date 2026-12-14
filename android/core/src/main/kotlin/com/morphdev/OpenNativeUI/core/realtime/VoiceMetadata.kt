package com.morphdev.OpenNativeUI.core.realtime

import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

/**
 * Builds and merges the `meta.voice` payload persisted alongside Realtime chat
 * messages. Unknown existing fields are preserved on merge.
 */
object VoiceMetadata {
    const val KEY = "voice"

    fun user(
        callId: String?,
        inputItemId: String?,
        model: String?,
    ): JsonObject = buildJsonObject {
        put("call_id", callId?.let(::JsonPrimitive) ?: JsonNull)
        put("input_item_id", inputItemId?.let(::JsonPrimitive) ?: JsonNull)
        put("model", model?.let(::JsonPrimitive) ?: JsonNull)
        put("voice", true)
    }

    fun assistant(
        callId: String?,
        inputItemId: String?,
        model: String?,
        status: String?,
        superseded: Boolean = false,
    ): JsonObject = buildJsonObject {
        put("call_id", callId?.let(::JsonPrimitive) ?: JsonNull)
        put("input_item_id", inputItemId?.let(::JsonPrimitive) ?: JsonNull)
        put("model", model?.let(::JsonPrimitive) ?: JsonNull)
        put("function", "generate_chat_completion")
        put("task", status?.let(::JsonPrimitive) ?: JsonNull)
        put("voice", true)
        if (superseded) put("superseded", true)
    }

    /** Records spoken text by item ID without dropping earlier speech segments. */
    fun withSpeech(base: JsonObject?, itemId: String, text: String): JsonObject {
        val existing = (base?.get(KEY) as? JsonObject)?.get("speech") as? JsonObject
        val speech = buildJsonObject {
            existing?.forEach { (key, value) -> put(key, value) }
            put(itemId, text)
        }
        return merge(base, buildJsonObject { put("speech", speech) })
    }

    /** Shallow merge of the `voice` object; all other metadata keys are retained. */
    fun merge(base: JsonObject?, patch: JsonObject): JsonObject {
        val mergedVoice = buildJsonObject {
            ((base?.get(KEY) as? JsonObject) ?: JsonObject(emptyMap()))
                .forEach { (key, value) -> put(key, value) }
            patch.forEach { (key, value) -> put(key, value) }
        }
        val root = buildJsonObject {
            base?.forEach { (key, value) -> put(key, value) }
            put(KEY, mergedVoice)
        }
        return root
    }

    fun callId(meta: JsonObject?): String? =
        (meta?.get(KEY) as? JsonObject)?.get("call_id")?.jsonPrimitive?.contentOrNull

    fun speechItemIds(meta: JsonObject?): List<String> =
        ((meta?.get(KEY) as? JsonObject)?.get("speech") as? JsonObject)
            ?.keys
            ?.toList()
            ?: emptyList()

    fun isSuperseded(meta: JsonObject?): Boolean =
        (meta?.get(KEY) as? JsonObject)?.get("superseded")?.jsonPrimitive?.contentOrNull
            ?.toBoolean() == true

    fun voiceObject(meta: JsonObject?): JsonObject? = meta?.get(KEY) as? JsonObject

    fun speechText(meta: JsonObject?, itemId: String): String? =
        ((meta?.get(KEY) as? JsonObject)?.get("speech") as? JsonObject)
            ?.get(itemId)
            ?.jsonPrimitive
            ?.contentOrNull

}
