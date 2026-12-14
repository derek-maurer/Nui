package com.morphdev.OpenNativeUI.core

import com.morphdev.OpenNativeUI.core.chat.CitationParser
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CitationParserTest {
    @Test
    fun flattensMetadataAndFallsBackToBundleUrls() {
        val sources = Json.parseToJsonElement(
            """
            [
              {
                "document": ["Kotlin docs", "Compose docs"],
                "metadata": [
                  {"source": "https://kotlinlang.org/docs/home.html", "title": "Kotlin"}
                ],
                "source": {"urls": ["https://kotlinlang.org/docs/home.html", "https://developer.android.com/compose"]}
              }
            ]
            """.trimIndent(),
        )

        val citations = CitationParser.flatten(sources)

        assertEquals(2, citations.size)
        assertEquals("https://kotlinlang.org/docs/home.html", citations[0].url)
        assertEquals("Kotlin", citations[0].title)
        assertEquals("https://developer.android.com/compose", citations[1].url)
        assertEquals("Compose docs", citations[1].title)
    }

    @Test
    fun dropsEntriesWithoutUrls() {
        val sources = Json.parseToJsonElement(
            """
            [{"document": ["No url here"], "metadata": [{"title": "Missing"}]}]
            """.trimIndent(),
        )

        assertTrue(CitationParser.flatten(sources).isEmpty())
    }

    @Test
    fun handlesMissingSources() {
        assertTrue(CitationParser.flatten(null).isEmpty())
        assertTrue(CitationParser.flatten(Json.parseToJsonElement("{}")).isEmpty())
    }

    @Test
    fun derivesDomainAndFavicon() {
        assertEquals(
            "example.com",
            CitationParser.domain("https://www.example.com/a/b?c=d"),
        )
        assertEquals(
            "https://www.google.com/s2/favicons?domain=example.com&sz=64",
            CitationParser.faviconUrl("https://www.example.com/a"),
        )
    }
}
