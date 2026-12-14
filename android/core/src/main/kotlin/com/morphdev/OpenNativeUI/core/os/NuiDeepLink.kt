package com.morphdev.OpenNativeUI.core.os

import java.net.URI
import java.net.URLDecoder

sealed interface NuiRoute {
    data class Chat(val id: String) : NuiRoute
    data class NewChat(val prompt: String?) : NuiRoute
    data class Share(val session: String?) : NuiRoute
    data object Voice : NuiRoute
    data object McpAuth : NuiRoute
    data object HermesAuth : NuiRoute
}

object NuiDeepLink {
    const val SCHEME = "opennativeui"

    fun parse(value: String): NuiRoute? {
        val uri = runCatching { URI(value) }.getOrNull() ?: return null
        if (!uri.scheme.equals(SCHEME, ignoreCase = true)) return null
        if (uri.userInfo != null || uri.port != -1 || uri.fragment != null) return null
        val host = uri.host?.lowercase() ?: return null
        val query = parseQuery(uri.rawQuery)
        return when (host) {
            "chat" -> {
                val path = uri.path.orEmpty().trim('/')
                if (path.isEmpty() || path.contains('/') || query.isNotEmpty()) return null
                val id = decode(path) ?: return null
                if (id.isEmpty()) return null
                NuiRoute.Chat(id)
            }
            "new-chat" -> {
                val prompt = query["prompt"]
                if (prompt != null && prompt.length > 20_000) return null
                NuiRoute.NewChat(prompt)
            }
            "share" -> {
                val session = query["session"]
                if (session != null && session.length > 256) return null
                NuiRoute.Share(session)
            }
            "voice" -> NuiRoute.Voice
            "mcp-auth" -> NuiRoute.McpAuth
            "hermes-auth" -> NuiRoute.HermesAuth
            else -> null
        }
    }

    fun chatUrl(id: String): String =
        "$SCHEME://chat/${java.net.URLEncoder.encode(id, "UTF-8").replace("+", "%20")}"

    fun newChatUrl(prompt: String? = null): String {
        val base = "$SCHEME://new-chat"
        if (prompt.isNullOrEmpty()) return base
        val encoded = java.net.URLEncoder.encode(prompt.take(20_000), "UTF-8")
        return "$base?prompt=$encoded"
    }

    private fun parseQuery(raw: String?): Map<String, String> =
        raw.orEmpty().split("&").filter { it.isNotEmpty() }.mapNotNull { pair ->
            val pieces = pair.split("=", limit = 2)
            val name = decode(pieces[0]) ?: return@mapNotNull null
            name to (pieces.getOrNull(1)?.let { decode(it) } ?: "")
        }.toMap()

    private fun decode(value: String): String? =
        runCatching { URLDecoder.decode(value, "UTF-8") }.getOrNull()
}
