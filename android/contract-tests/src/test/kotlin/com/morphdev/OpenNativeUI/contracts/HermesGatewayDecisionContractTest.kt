package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.backends.hermesgateway.parseHermesGatewayDecision
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class HermesGatewayDecisionContractTest {
    private fun payload(text: String) = Json.parseToJsonElement(text).jsonObject

    @Test
    fun parsesApprovalDecision() {
        val decision = parseHermesGatewayDecision(
            payload(
                """
                {"type":"approval.request","session_id":"s1","payload":{
                  "request_id":"r1","prompt":"Run the tool?",
                  "choices":["once","deny"]
                }}
                """.trimIndent(),
            ),
        )
        assertEquals("s1", decision?.sessionId)
        assertEquals("r1", decision?.requestId)
        assertEquals("approval", decision?.kind)
        assertEquals("Run the tool?", decision?.prompt)
        assertEquals(listOf("once", "deny"), decision?.choices)
        assertEquals("s1|r1", decision?.id)
    }

    @Test
    fun parsesClarifyWithDefaultsAndTopLevelFields() {
        val decision = parseHermesGatewayDecision(
            payload(
                """{"type":"clarify.request","session_id":"s2","request_id":"r2","question":"Which profile?"}""",
            ),
        )
        assertEquals("s2", decision?.sessionId)
        assertEquals("r2", decision?.requestId)
        assertEquals("clarify", decision?.kind)
        assertEquals("Which profile?", decision?.prompt)
        assertEquals(emptyList<String>(), decision?.choices)
    }

    @Test
    fun ignoresNonDecisionEvents() {
        assertNull(parseHermesGatewayDecision(payload("""{"type":"message.delta"}""")))
        assertNull(
            parseHermesGatewayDecision(
                payload("""{"type":"approval.request","payload":{"prompt":"missing ids"}}"""),
            ),
        )
    }
}
