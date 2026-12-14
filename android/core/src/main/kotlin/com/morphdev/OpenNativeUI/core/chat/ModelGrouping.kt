package com.morphdev.OpenNativeUI.core.chat

import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatModel

/** One section of the model picker: favorites, or the models served by one provider. */
data class ModelSourceGroup(
    val id: String,
    val title: String,
    val models: List<ChatModel>,
) {
    val isFavorites: Boolean get() = id == "favorites"
}

/**
 * Groups models the same way the iOS/React Native picker does: by the source
 * that serves them (Open WebUI prefixes ids with the connection name), with the
 * pinned models repeated in a Favorites section and sorted first inside each
 * provider.
 */
object ModelGrouping {
    private val sourceNames = mapOf(
        "ollama" to "Ollama",
        "opencode" to "OpenCode",
        "openai" to "OpenAI",
        "openrouter" to "OpenRouter",
        "anthropic" to "Anthropic",
        "groq" to "Groq",
        "zen" to "Zen",
        "google" to "Google",
        "mistral" to "Mistral",
        "hermes" to "Hermes",
    )

    /** Resolves a model's provider. A dotted version (`gpt-4.1`) is not a source. */
    fun source(model: ChatModel): Pair<String, String> {
        val owner = model.ownedBy.trim()
        val lowerOwner = owner.lowercase()

        if (lowerOwner == "ollama") {
            return "source:ollama" to "Ollama"
        }

        val dot = model.id.indexOf('.')
        if (dot > 0) {
            val prefix = model.id.substring(0, dot)
            val rest = model.id.substring(dot + 1)
            if (prefix.firstOrNull()?.isLetter() == true &&
                rest.firstOrNull()?.isLetter() == true
            ) {
                val key = prefix.lowercase()
                return "source:$key" to displayName(key)
            }
        }

        if (owner.isNotEmpty() && lowerOwner != "openai") {
            return "source:$lowerOwner" to displayName(owner)
        }
        return "server" to "Server models"
    }

    fun displayName(source: String): String {
        val key = source.lowercase()
        sourceNames[key]?.let { return it }
        return source
            .replace("_", " ")
            .replace("-", " ")
            .split(" ")
            .filter { it.isNotEmpty() }
            .joinToString(" ") { word ->
                word.replaceFirstChar { it.uppercase() }
            }
    }

    fun matches(model: ChatModel, query: String): Boolean {
        val needle = query.trim().lowercase()
        if (needle.isEmpty()) return true
        val source = source(model)
        return listOf(model.name, model.id, model.ownedBy, source.second)
            .any { it.lowercase().contains(needle) }
    }

    /**
     * Builds the picker sections: Favorites first (when any pinned model is in
     * the filtered set), then one section per provider, sorted by title.
     */
    fun sections(
        models: List<ChatModel>,
        query: String,
        pinnedIds: List<String>,
    ): List<ModelSourceGroup> {
        val filtered = models.filter { matches(it, query) }

        val sections = ArrayList<ModelSourceGroup>()
        val favorites = pinnedIds.mapNotNull { id ->
            filtered.firstOrNull { it.id == id }
        }
        if (favorites.isNotEmpty()) {
            sections.add(
                ModelSourceGroup(id = "favorites", title = "Favorites", models = favorites),
            )
        }

        val groups = linkedMapOf<String, Pair<String, MutableList<ChatModel>>>()
        for (model in filtered) {
            val (key, title) = source(model)
            groups.getOrPut(key) { title to mutableListOf() }.second.add(model)
        }

        val pinOrder = pinnedIds.withIndex().associate { (index, id) -> id to index }
        groups.entries
            .sortedBy { it.value.first.lowercase() }
            .forEach { (key, entry) ->
                val (title, groupModels) = entry
                val sorted = groupModels.sortedWith(
                    compareBy<ChatModel> { pinOrder[it.id] ?: Int.MAX_VALUE }
                        .thenBy { it.name.lowercase() },
                )
                sections.add(ModelSourceGroup(id = key, title = title, models = sorted))
            }
        return sections
    }
}
