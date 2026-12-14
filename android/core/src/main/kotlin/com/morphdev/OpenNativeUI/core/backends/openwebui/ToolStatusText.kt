package com.morphdev.OpenNativeUI.core.backends.openwebui

/**
 * Turns raw tool identifiers in live status rows into short, human labels.
 *
 * Open WebUI and MCP describe progress with names like `search_web`,
 * `get_current_timestamp`, or `mcp_1a2b3c4d_read_file`. Those read like
 * implementation details next to an answer, so the status row prefers
 * "Exploring web search, current time" instead.
 */
private val toolLabels = mapOf(
    "search_web" to "web search",
    "web_search" to "web search",
    "get_current_timestamp" to "current time",
    "get_current_time" to "current time",
    "current_timestamp" to "current time",
    "fetch_url" to "web page",
    "open_url" to "web page",
    "read_url" to "web page",
    "scrape_url" to "web page",
    "web_scrape" to "web page",
    "web_fetch" to "web page",
    "python" to "code",
    "code_interpreter" to "code",
    "execute_code" to "code",
    "run_code" to "code",
    "search_files" to "file search",
    "file_search" to "file search",
    "list_files" to "files",
    "read_file" to "read file",
    "write_file" to "write file",
    "create_file" to "create file",
    "generate_image" to "image generation",
    "image_generation" to "image generation",
    "create_image" to "image generation",
    "knowledge_search" to "knowledge search",
    "search_knowledge" to "knowledge search",
    "query_knowledge_bases" to "knowledge search",
    "calculator" to "calculator",
    "search_memory" to "memory",
    "get_weather" to "weather",
)

private val mcpPrefix = Regex("""\bmcp_[0-9a-fA-F]{8}_""")
private val snakeToken = Regex("""\b[A-Za-z][A-Za-z0-9]*(?:_[A-Za-z0-9]+)+\b""")
private val knownLabels = Regex(
    toolLabels.keys
        .sortedByDescending { it.length }
        .joinToString("|", prefix = """\b(?:""", postfix = """)\b"""),
    RegexOption.IGNORE_CASE,
)

/**
 * Returns [text] with tool identifiers replaced by friendly labels. Text
 * without tool names is returned unchanged, so the conversion is safe to
 * apply more than once.
 */
fun friendlyToolStatusText(text: String): String {
    if (text.isEmpty()) return text
    var result = text.replace(mcpPrefix, "")
    result = knownLabels.replace(result) { match ->
        toolLabels[match.value.lowercase()] ?: match.value
    }
    result = result.replace(snakeToken) { match -> humanizeTool(match.value) }
    return result.replaceFirstChar { first ->
        if (first.isLowerCase()) first.titlecase() else first.toString()
    }
}

/**
 * A live progress row for a tool call the model just started or finished.
 * Open WebUI's native function-calling path streams the call itself instead of
 * emitting a `status` event, so the client derives the label.
 */
fun toolProgressLabel(name: String, done: Boolean): String =
    when (normalizedToolName(name)) {
        "search_web", "web_search" ->
            if (done) "Searched the web" else "Searching the web"
        "fetch_url", "open_url", "read_url", "scrape_url", "web_scrape", "web_fetch" ->
            if (done) "Read the web page" else "Reading the web page"
        "get_current_timestamp", "get_current_time", "current_timestamp" ->
            if (done) "Checked the current time" else "Checking the current time"
        "knowledge_search", "search_knowledge", "query_knowledge_bases" ->
            if (done) "Searched knowledge" else "Searching knowledge"
        "generate_image", "image_generation", "create_image" ->
            if (done) "Generated an image" else "Generating an image"
        "python", "code_interpreter", "execute_code", "run_code" ->
            if (done) "Ran code" else "Running code"
        "read_file" -> if (done) "Read a file" else "Reading a file"
        "search_files", "file_search" ->
            if (done) "Searched files" else "Searching files"
        else -> {
            val label = friendlyToolStatusText(name).replaceFirstChar { first ->
                if (first.isUpperCase()) first.lowercase() else first.toString()
            }
            if (done) "Ran $label" else "Running $label"
        }
    }

/** The icon/action family for a tool name, used by the inline status row. */
fun toolProgressAction(name: String): String =
    when (normalizedToolName(name)) {
        "search_web", "web_search", "fetch_url", "open_url", "read_url",
        "scrape_url", "web_scrape", "web_fetch" -> "web_search"
        "knowledge_search", "search_knowledge", "query_knowledge_bases" ->
            "knowledge_search"
        else -> "tool"
    }

private fun normalizedToolName(name: String): String =
    name.replace(mcpPrefix, "")
        .trim()
        .split('.', ':')
        .lastOrNull()
        .orEmpty()
        .ifEmpty { name.trim() }
        .lowercase()

private fun humanizeTool(token: String): String {
    val lower = token.lowercase()
    toolLabels[lower]?.let { return it }
    val words = lower.split('_').filter { it.isNotEmpty() }
    if (words.isEmpty()) return token
    return words.joinToString(" ")
}
