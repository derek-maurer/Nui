package com.morphdev.OpenNativeUI.core

import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatModel
import com.morphdev.OpenNativeUI.core.chat.ModelGrouping
import org.junit.Assert.assertEquals
import org.junit.Test

class ModelGroupingTest {
    private fun model(
        id: String,
        name: String = id,
        ownedBy: String = "openai",
    ) = ChatModel(id = id, name = name, ownedBy = ownedBy)

    @Test
    fun splitsOllamaAndOpenCodeIntoProviderSections() {
        val models = listOf(
            model("ollama.deepseek-v4.1-flash:1017", ownedBy = "ollama"),
            model("ollama.glm-5.3-flash", ownedBy = "ollama"),
            model("opencode.qwen3-coder", ownedBy = "opencode"),
            model("opencode.kimi-k2", ownedBy = "opencode"),
        )

        val sections = ModelGrouping.sections(models, query = "", pinnedIds = emptyList())

        assertEquals(listOf("Ollama", "OpenCode"), sections.map { it.title })
        assertEquals(
            listOf("ollama.deepseek-v4.1-flash:1017", "ollama.glm-5.3-flash"),
            sections[0].models.map { it.id },
        )
        assertEquals(
            listOf("opencode.kimi-k2", "opencode.qwen3-coder"),
            sections[1].models.map { it.id },
        )
    }

    @Test
    fun versionDotsAreNotTreatedAsProviders() {
        assertEquals("Server models", ModelGrouping.source(model("gpt-4.1")).second)
        assertEquals("Server models", ModelGrouping.source(model("qwen3.5")).second)
    }

    @Test
    fun favoritesAreRepeatedAndSortedFirst() {
        val models = listOf(
            model("ollama.a", name = "A", ownedBy = "ollama"),
            model("ollama.b", name = "B", ownedBy = "ollama"),
            model("opencode.c", name = "C", ownedBy = "opencode"),
        )

        val sections = ModelGrouping.sections(
            models,
            query = "",
            pinnedIds = listOf("opencode.c", "ollama.b"),
        )

        assertEquals("Favorites", sections.first().title)
        assertEquals(listOf("opencode.c", "ollama.b"), sections.first().models.map { it.id })
        assertEquals("Ollama", sections[1].title)
        assertEquals(listOf("ollama.b", "ollama.a"), sections[1].models.map { it.id })
    }

    @Test
    fun searchMatchesProviderNames() {
        val models = listOf(
            model("ollama.a", ownedBy = "ollama"),
            model("opencode.c", ownedBy = "opencode"),
        )

        val sections = ModelGrouping.sections(
            models,
            query = "open",
            pinnedIds = emptyList(),
        )

        assertEquals(listOf("OpenCode"), sections.map { it.title })
    }
}
