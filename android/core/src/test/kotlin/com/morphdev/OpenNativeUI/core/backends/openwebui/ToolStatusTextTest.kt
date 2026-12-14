package com.morphdev.OpenNativeUI.core.backends.openwebui

import org.junit.Assert.assertEquals
import org.junit.Test

class ToolStatusTextTest {
    @Test
    fun humanizesKnownToolNames() {
        assertEquals(
            "Exploring web search, current time",
            friendlyToolStatusText("Exploring search_web, get_current_timestamp"),
        )
        assertEquals(
            "Searched web search",
            friendlyToolStatusText("Searched search_web"),
        )
    }

    @Test
    fun stripsMcpHashPrefix() {
        assertEquals(
            "Running read file",
            friendlyToolStatusText("Running mcp_1a2b3c4d_read_file"),
        )
        assertEquals(
            "Ran image generation",
            friendlyToolStatusText("Ran mcp_deadbeef_generate_image"),
        )
    }

    @Test
    fun humanizesUnknownSnakeCaseTools() {
        assertEquals(
            "Exploring my custom tool",
            friendlyToolStatusText("Exploring my_custom_tool"),
        )
    }

    @Test
    fun leavesPlainSentencesAlone() {
        assertEquals(
            "Searched 3 sites",
            friendlyToolStatusText("Searched 3 sites"),
        )
        assertEquals(
            "Search failed — no results returned",
            friendlyToolStatusText("Search failed — no results returned"),
        )
    }

    @Test
    fun progressLabelsDescribeWebSearchAndFetch() {
        assertEquals("Searching the web", toolProgressLabel("search_web", done = false))
        assertEquals("Searched the web", toolProgressLabel("search_web", done = true))
        assertEquals("Reading the web page", toolProgressLabel("fetch_url", done = false))
        assertEquals("Read the web page", toolProgressLabel("fetch_url", done = true))
        assertEquals("Read a file", toolProgressLabel("mcp_1a2b3c4d_read_file", done = true))
        assertEquals(
            "Running my custom tool",
            toolProgressLabel("my_custom_tool", done = false),
        )
        assertEquals(
            "Reading the web page",
            toolProgressLabel("builtin.fetch_url", done = false),
        )
    }

    @Test
    fun friendlyTextIsIdempotent() {
        val once = friendlyToolStatusText(
            "Exploring search_web, get_current_timestamp",
        )
        assertEquals(once, friendlyToolStatusText(once))
    }
}
