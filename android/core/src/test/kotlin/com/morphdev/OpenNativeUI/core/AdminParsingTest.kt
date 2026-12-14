package com.morphdev.OpenNativeUI.core

import com.morphdev.OpenNativeUI.core.backends.direct.parseRunningModel
import com.morphdev.OpenNativeUI.core.backends.hermes.hermesRows
import com.morphdev.OpenNativeUI.core.backends.hermes.parseHermesJob
import com.morphdev.OpenNativeUI.core.backends.hermes.parseNamedResource
import com.morphdev.OpenNativeUI.core.backends.openwebui.parseTools
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AdminParsingTest {
    @Test
    fun parsesToolsFromBareArrayAndEnvelope() {
        val bare = Json.parseToJsonElement(
            """[{"id":"web_search","name":"Web Search","authenticated":true,"meta":{"description":"Search the web"}}]""",
        )
        val parsed = parseTools(bare)
        assertEquals(1, parsed.size)
        assertEquals("web_search", parsed[0].id)
        assertEquals("Web Search", parsed[0].name)
        assertEquals("Search the web", parsed[0].description)
        assertTrue(parsed[0].authenticated)

        val wrapped = Json.parseToJsonElement(
            """{"data":[{"id":"mcp:files","name":"Files MCP","authenticated":false}]}""",
        )
        val wrappedParsed = parseTools(wrapped)
        assertEquals(1, wrappedParsed.size)
        assertEquals("mcp:files", wrappedParsed[0].id)
        assertFalse(wrappedParsed[0].authenticated)
    }

    @Test
    fun parsesRunningModels() {
        val element = Json.parseToJsonElement(
            """{"name":"llama3.2:latest","size":2019393189,"size_vram":2019393189,"expires_at":"2026-12-02T12:00:00Z"}""",
        )
        val model = parseRunningModel(element)
        assertEquals("llama3.2:latest", model?.id)
        assertEquals(2019393189L, model?.size)
        assertEquals("2026-12-02T12:00:00Z", model?.expiresAt)
    }
}

class HermesAdminParsingTest {
    @Test
    fun parsesJobsAndNamedResources() {
        val job = parseHermesJob(
            Json.parseToJsonElement(
                """{"id":"job-1","name":"Nightly digest","schedule":"0 9 * * *","disabled":true}""",
            ),
        )
        assertEquals("job-1", job?.id)
        assertEquals("Nightly digest", job?.name)
        assertEquals("0 9 * * *", job?.schedule)
        assertTrue(job?.disabled == true)

        val skill = parseNamedResource(Json.parseToJsonElement(""""Summarize""""))
        assertEquals("Summarize", skill?.name)

        val toolset = parseNamedResource(
            Json.parseToJsonElement("""{"id":"ts-1","name":"Workspace tools"}"""),
        )
        assertEquals("ts-1", toolset?.id)
        assertEquals("Workspace tools", toolset?.name)

        val rows = hermesRows(
            Json.parseToJsonElement("""{"jobs":[{"id":"job-2","name":"B"}]}"""),
            "jobs",
        )
        assertEquals(1, rows.size)
    }
}
