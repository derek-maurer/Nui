package com.morphdev.OpenNativeUI.core.chat

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

/** One cited page shown under an assistant message. */
data class Citation(val url: String, val title: String) {
    val domain: String get() = CitationParser.domain(url)

    val faviconUrl: String get() = CitationParser.faviconUrl(url)
}

/**
 * Flattens Open WebUI's nested source bundles into citations.
 *
 * The model writes `[N]` against the flat concatenation of
 * `sources[i].metadata[]`, so bundles without per-doc URLs fall back to the
 * bundle-level `source.urls[j]`. Entries without any usable URL are dropped.
 */
object CitationParser {
    fun flatten(sources: JsonElement?): List<Citation> {
        val bundles = sources as? JsonArray ?: return emptyList()
        val citations = ArrayList<Citation>()
        for (bundle in bundles) {
            val objectValue = bundle as? JsonObject ?: continue
            val documents = stringList(objectValue["document"])
            val metadata = (objectValue["metadata"] as? JsonArray)
                ?.mapNotNull { it as? JsonObject }
                .orEmpty()
            val fallbackUrls = stringList(
                (objectValue["source"] as? JsonObject)?.get("urls"),
            )

            val count = maxOf(documents.size, metadata.size)
            for (index in 0 until count) {
                val meta = metadata.getOrNull(index)
                val url = meta?.string("source")
                    ?: fallbackUrls.getOrNull(index)
                    ?: continue
                if (url.isEmpty()) continue
                val title = meta?.string("title")
                    ?: meta?.string("name")
                    ?: documents.getOrNull(index)
                    ?: url
                citations.add(Citation(url = url, title = title))
            }
        }
        return citations
    }

    fun domain(url: String): String {
        val host = runCatching { java.net.URI(url).host }
            .getOrNull()
            ?.takeIf { it.isNotEmpty() }
            ?: return url
        return host.removePrefix("www.")
    }

    fun faviconUrl(url: String, size: Int = 64): String =
        "https://www.google.com/s2/favicons?domain=${domain(url)}&sz=$size"

    private fun stringList(element: JsonElement?): List<String> =
        (element as? JsonArray)
            ?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }
            .orEmpty()

    private fun JsonObject.string(key: String): String? =
        (this[key] as? JsonPrimitive)?.contentOrNull
}
