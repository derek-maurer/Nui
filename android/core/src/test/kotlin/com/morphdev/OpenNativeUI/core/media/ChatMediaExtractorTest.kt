package com.morphdev.OpenNativeUI.core.media

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatMediaExtractorTest {
    @Test
    fun findsBareYouTubeLinks() {
        val previews = ChatMediaExtractor.previews(
            "Watch this: https://youtu.be/dQw4w9WgXcQ.",
        )
        assertEquals(1, previews.size)
        assertEquals(ChatMediaPreview.Kind.YouTube, previews[0].kind)
        assertEquals("youtube:dQw4w9WgXcQ", previews[0].id)
        assertEquals(
            "https://youtu.be/dQw4w9WgXcQ",
            previews[0].url,
        )
        assertEquals(
            "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg",
            previews[0].imageUrl,
        )
        assertEquals(null, previews[0].title)
    }

    @Test
    fun canonicalizesYouTubeUrlForms() {
        val urls = listOf(
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s",
            "https://m.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://music.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://youtube.com/shorts/dQw4w9WgXcQ",
            "https://www.youtube.com/embed/dQw4w9WgXcQ",
            "https://www.youtube.com/live/dQw4w9WgXcQ",
        )
        urls.forEach { raw ->
            val previews = ChatMediaExtractor.previews(raw)
            assertEquals(raw, 1, previews.size)
            assertEquals(raw, "youtube:dQw4w9WgXcQ", previews[0].id)
        }
    }

    @Test
    fun keepsYouTubeStartTimes() {
        val previews = ChatMediaExtractor.previews(
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s",
        )
        assertEquals(1, previews.size)
        assertTrue(previews[0].url.contains("t=42s"))
    }

    @Test
    fun nonVideoYouTubeLinksAreIgnored() {
        assertTrue(
            ChatMediaExtractor.previews(
                "https://www.youtube.com/@somechannel/videos",
            ).isEmpty(),
        )
        assertTrue(
            ChatMediaExtractor.previews(
                "https://www.youtube.com/watch?v=short",
            ).isEmpty(),
        )
    }

    @Test
    fun markdownLabelsBecomeTitles() {
        val previews = ChatMediaExtractor.previews(
            "[Great talk](https://www.youtube.com/watch?v=dQw4w9WgXcQ)",
        )
        assertEquals(1, previews.size)
        assertEquals(ChatMediaPreview.Kind.YouTube, previews[0].kind)
        assertEquals("Great talk", previews[0].title)
    }

    @Test
    fun markdownImagesBecomeImageCards() {
        val previews = ChatMediaExtractor.previews(
            """Here: ![A cat](https://example.com/cat.png "Cat photo")""",
        )
        assertEquals(1, previews.size)
        assertEquals(ChatMediaPreview.Kind.Image, previews[0].kind)
        assertEquals("A cat", previews[0].title)
        assertEquals("https://example.com/cat.png", previews[0].imageUrl)
    }

    @Test
    fun bareImageExtensionsBecomeImageCards() {
        val previews = ChatMediaExtractor.previews(
            "Photo: https://example.com/photo.jpg?size=large",
        )
        assertEquals(1, previews.size)
        assertEquals(ChatMediaPreview.Kind.Image, previews[0].kind)
        assertEquals(
            "https://example.com/photo.jpg?size=large",
            previews[0].url,
        )
    }

    @Test
    fun knownImageHostsDoNotNeedAnExtension() {
        val previews = ChatMediaExtractor.previews(
            "https://pbs.twimg.com/media/ABC123",
        )
        assertEquals(1, previews.size)
        assertEquals(ChatMediaPreview.Kind.Image, previews[0].kind)
    }

    @Test
    fun plainWebLinksStayText() {
        assertTrue(
            ChatMediaExtractor.previews(
                "Read more at https://example.com/article.",
            ).isEmpty(),
        )
    }

    @Test
    fun codeIsNeverPromoted() {
        val content = """
            ```
            https://youtu.be/dQw4w9WgXcQ
            ```
            Inline `https://example.com/photo.jpg` stays code.
        """.trimIndent()
        assertTrue(ChatMediaExtractor.previews(content).isEmpty())
    }

    @Test
    fun duplicateMediaIsDedupedInOrder() {
        val content = """
            First https://youtu.be/dQw4w9WgXcQ
            Again https://www.youtube.com/watch?v=dQw4w9WgXcQ
            Then ![pic](https://example.com/pic.png)
        """.trimIndent()
        val previews = ChatMediaExtractor.previews(content)
        assertEquals(2, previews.size)
        assertEquals(ChatMediaPreview.Kind.YouTube, previews[0].kind)
        assertEquals(ChatMediaPreview.Kind.Image, previews[1].kind)
    }

    @Test
    fun limitCapsTheCards() {
        val content = (0 until 6)
            .joinToString("\n") { "https://example.com/$it.png" }
        assertEquals(3, ChatMediaExtractor.previews(content, limit = 3).size)
    }

    @Test
    fun youTubeDestinationWinsOverImageSyntax() {
        val previews = ChatMediaExtractor.previews(
            "![video](https://youtu.be/dQw4w9WgXcQ)",
        )
        assertEquals(1, previews.size)
        assertEquals(ChatMediaPreview.Kind.YouTube, previews[0].kind)
    }

    @Test
    fun punctuationAndBalancedBracketsAreTrimmed() {
        val previews = ChatMediaExtractor.previews(
            "(https://example.com/photo.png).",
        )
        assertEquals(1, previews.size)
        assertEquals("https://example.com/photo.png", previews[0].url)
    }
}
