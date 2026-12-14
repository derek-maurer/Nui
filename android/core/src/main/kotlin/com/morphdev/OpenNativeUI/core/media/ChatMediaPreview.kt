package com.morphdev.OpenNativeUI.core.media

import java.net.URI
import java.net.URLDecoder
import java.nio.charset.StandardCharsets

/**
 * A piece of rich media found in an assistant reply: a direct image or a
 * YouTube video. The transcript renders these as native cards instead of
 * leaving the URL as plain text.
 */
data class ChatMediaPreview(
    /** Stable dedupe key: `image:<url>` or `youtube:<videoID>`. */
    val id: String,
    val kind: Kind,
    /** What a tap opens. */
    val url: String,
    /** The image to show: the image itself, or a YouTube thumbnail. */
    val imageUrl: String?,
    /** Link label or image alt text, when the markdown supplied one. */
    val title: String?,
) {
    enum class Kind {
        Image,
        YouTube,
    }
}

/**
 * Finds image and YouTube links in assistant Markdown. Bare URLs and
 * `[label](url)` destinations are both considered; URLs inside fenced or
 * inline code are ignored. Results keep their order of appearance and are
 * de-duplicated by canonical URL/video id.
 */
object ChatMediaExtractor {
    fun previews(content: String, limit: Int = 4): List<ChatMediaPreview> {
        if (limit <= 0 || content.isEmpty()) return emptyList()
        if (!content.contains("://") &&
            !content.contains("www.", ignoreCase = true) &&
            !content.contains("![")
        ) {
            return emptyList()
        }

        val source = blankCode(content)
        val scan = StringBuilder(source)
        val found = mutableListOf<Pair<Int, ChatMediaPreview>>()
        val seen = mutableSetOf<String>()

        fun add(preview: ChatMediaPreview?, location: Int) {
            if (preview == null) return
            if (!seen.add(preview.id)) return
            found += location to preview
        }

        IMAGE_PATTERN.findAll(source).forEach { match ->
            val alt = match.groupValues[1]
            val destination = match.groupValues[2]
            add(
                classify(destination, cleanedTitle(alt), explicitImage = true),
                match.range.first,
            )
            blank(scan, match.range)
        }

        LINK_PATTERN.findAll(source).forEach { match ->
            val label = match.groupValues[1]
            val destination = match.groupValues[2]
            add(
                classify(destination, cleanedTitle(label), explicitImage = false),
                match.range.first,
            )
            blank(scan, match.range)
        }

        BARE_URL_PATTERN.findAll(scan).forEach { match ->
            add(
                classify(match.value, title = null, explicitImage = false),
                match.range.first,
            )
        }

        return found
            .sortedBy { it.first }
            .take(limit)
            .map { it.second }
    }

    // MARK: - Classification

    private fun classify(
        destination: String,
        title: String?,
        explicitImage: Boolean,
    ): ChatMediaPreview? {
        val url = webUrl(destination) ?: return null
        youTubeId(url)?.let { videoId ->
            return ChatMediaPreview(
                id = "youtube:$videoId",
                kind = ChatMediaPreview.Kind.YouTube,
                url = url.toString(),
                imageUrl = "https://i.ytimg.com/vi/$videoId/hqdefault.jpg",
                title = title,
            )
        }
        if (explicitImage || isImageUrl(url)) {
            return ChatMediaPreview(
                id = "image:${url}",
                kind = ChatMediaPreview.Kind.Image,
                url = url.toString(),
                imageUrl = url.toString(),
                title = title,
            )
        }
        return null
    }

    private fun webUrl(raw: String): URI? {
        var candidate = trimTrailing(raw.trim())
        if (candidate.startsWith("www.", ignoreCase = true)) {
            candidate = "https://$candidate"
        }
        val url = runCatching { URI(candidate) }.getOrNull() ?: return null
        val scheme = url.scheme?.lowercase() ?: return null
        if (scheme != "http" && scheme != "https") return null
        if (url.host.isNullOrBlank()) return null
        return url
    }

    private fun trimTrailing(value: String): String {
        var candidate = value
        while (candidate.isNotEmpty() && candidate.last() in ".,;:!?…") {
            candidate = candidate.dropLast(1)
        }
        val brackets = mapOf(')' to '(', ']' to '[', '}' to '{')
        var changed = true
        while (changed && candidate.isNotEmpty()) {
            changed = false
            val last = candidate.last()
            val opener = brackets[last] ?: break
            if (candidate.count { it == last } > candidate.count { it == opener }) {
                candidate = candidate.dropLast(1)
                changed = true
            }
        }
        return candidate
    }

    private fun youTubeId(url: URI): String? {
        var host = url.host?.lowercase() ?: return null
        if (host.startsWith("www.")) host = host.removePrefix("www.")
        val path = url.path.orEmpty()
            .trim('/')
            .split('/')
            .filter { it.isNotBlank() }

        val candidate = when {
            host == "youtu.be" -> path.firstOrNull()
            host in youTubeHosts -> {
                queryValue(url.rawQuery, "v")
                    ?: if (path.firstOrNull() in youTubePathPrefixes) {
                        path.getOrNull(1)
                    } else {
                        null
                    }
            }
            else -> null
        }
        return candidate?.takeIf { it.matches(youTubeIdPattern) }
    }

    private fun queryValue(rawQuery: String?, name: String): String? {
        val entry = rawQuery
            ?.split('&')
            ?.firstOrNull { it.startsWith("$name=") }
            ?: return null
        return runCatching {
            URLDecoder.decode(
                entry.substringAfter('='),
                StandardCharsets.UTF_8.name(),
            )
        }.getOrNull()
    }

    private val youTubeHosts = setOf(
        "youtube.com",
        "m.youtube.com",
        "music.youtube.com",
        "youtube-nocookie.com",
    )

    private val youTubePathPrefixes = setOf("shorts", "embed", "live", "v")

    private val youTubeIdPattern = Regex("^[A-Za-z0-9_-]{11}$")

    private val imageExtensions = setOf(
        "png",
        "jpg",
        "jpeg",
        "gif",
        "webp",
        "heic",
        "heif",
        "avif",
        "bmp",
    )

    /** Hosts that serve images without an extension in the path. */
    private val imageHosts = setOf(
        "i.imgur.com",
        "pbs.twimg.com",
        "images.unsplash.com",
        "cdn.pixabay.com",
        "media.giphy.com",
        "i.giphy.com",
        "camo.githubusercontent.com",
        "avatars.githubusercontent.com",
        "upload.wikimedia.org",
        "media.licdn.com",
        "oaidalleapiprodscus.blob.core.windows.net",
    )

    private fun isImageUrl(url: URI): Boolean {
        val path = url.path.orEmpty()
        val extension = path.substringAfterLast('.', "").lowercase()
        if (extension == "svg") return false
        if (extension in imageExtensions) return true
        var host = url.host?.lowercase() ?: return false
        if (host.startsWith("www.")) host = host.removePrefix("www.")
        return host in imageHosts || host.endsWith(".giphy.com")
    }

    // MARK: - Markdown cleanup

    private fun cleanedTitle(raw: String): String? {
        val stripped = raw.replace(Regex("[*_`]"), "").trim()
        if (stripped.isEmpty() || stripped.startsWith("http", ignoreCase = true)) {
            return null
        }
        return stripped.take(140)
    }

    /**
     * Replaces fenced and inline code with spaces so URLs inside them are
     * never promoted to media cards. Length is preserved so match ranges stay
     * aligned with the original content.
     */
    private fun blankCode(content: String): String {
        val mutable = StringBuilder(content)
        for (pattern in listOf(FENCED_CODE_PATTERN, INLINE_CODE_PATTERN)) {
            pattern.findAll(mutable).toList().asReversed().forEach { match ->
                blank(mutable, match.range)
            }
        }
        return mutable.toString()
    }

    private fun blank(builder: StringBuilder, range: IntRange) {
        for (index in range) {
            if (index in builder.indices) builder[index] = ' '
        }
    }

    // MARK: - Patterns

    private val IMAGE_PATTERN = Regex(
        """!\[([^\]]*)\]\(\s*<?([^)\s>]+)>?(?:\s+(?:"[^"]*"|'[^']*'))?\s*\)""",
    )

    private val LINK_PATTERN = Regex(
        """(?<!!)\[([^\]]*)\]\(\s*<?([^)\s>]+)>?(?:\s+(?:"[^"]*"|'[^']*'))?\s*\)""",
    )

    private val FENCED_CODE_PATTERN = Regex("""```[\s\S]*?```""")

    private val INLINE_CODE_PATTERN = Regex("""`[^`\n]*`""")

    private val BARE_URL_PATTERN = Regex(
        """(?i)\b(?:https?://|www\.)[^\s<>"'`]+""",
    )
}
