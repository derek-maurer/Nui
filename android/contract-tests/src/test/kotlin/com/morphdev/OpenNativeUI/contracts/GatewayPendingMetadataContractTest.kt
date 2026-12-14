package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.backends.hermesgateway.GatewayPendingKind
import com.morphdev.OpenNativeUI.core.backends.hermesgateway.GatewayPendingMetadata
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class GatewayPendingMetadataContractTest {
    private fun approval(
        id: String,
        createdAt: Long,
        choices: List<String> = emptyList(),
    ) = buildJsonObject {
        put(
            "pending_approval",
            buildJsonObject {
                put("id", id)
                put("session_id", "s1")
                put("prompt", "Run $id?")
                put("choices", buildJsonArray { choices.forEach { add(JsonPrimitive(it)) } })
                put("createdAtMs", createdAt)
                put("expiresAt", createdAt + GatewayPendingMetadata.TTL_MS)
            },
        )
    }

    private fun clarify(id: String, createdAt: Long) = buildJsonObject {
        put(
            "pending_clarify",
            buildJsonObject {
                put("id", id)
                put("session_id", "s1")
                put("question", "Clarify $id")
                put("createdAtMs", createdAt)
                put("expiresAt", createdAt + GatewayPendingMetadata.TTL_MS)
            },
        )
    }

    @Test
    fun routesCapAt256AndValidateProfiles() {
        val metadata = GatewayPendingMetadata()
        for (index in 0 until 300) {
            assertTrue(
                metadata.upsertRoute(
                    storedId = "stored-$index",
                    runtimeId = "runtime-$index",
                    profile = "default",
                    nowMs = index.toLong(),
                ),
            )
        }
        assertEquals(256, metadata.routes.size)
        assertEquals("runtime-299", metadata.runtimeIdForStored("stored-299"))
        assertNull(metadata.runtimeIdForStored("stored-0"))

        assertFalse(
            metadata.upsertRoute(
                storedId = "bad",
                runtimeId = "runtime",
                profile = "bad profile!",
                nowMs = 1,
            ),
        )
        assertFalse(
            metadata.upsertRoute(
                storedId = "bad",
                runtimeId = "runtime",
                profile = "a".repeat(65),
                nowMs = 1,
            ),
        )
    }

    @Test
    fun pendingCapAndTtl() {
        val metadata = GatewayPendingMetadata()
        for (index in 0 until 70) {
            metadata.applyResume(approval("d$index", index.toLong()), null, index.toLong())
        }
        metadata.prune(100)
        assertEquals(64, metadata.pending.size)
        assertFalse(metadata.pending.any { it.id == "d0" })
        assertTrue(metadata.pending.any { it.id == "d69" })

        val expiring = GatewayPendingMetadata()
        expiring.applyResume(approval("old", 0), null, 0)
        expiring.prune(GatewayPendingMetadata.TTL_MS + 1)
        assertTrue(expiring.pending.isEmpty())
    }

    @Test
    fun explicitNullClearsOnlyThatKindAndOmittedClearsNothing() {
        val metadata = GatewayPendingMetadata()
        metadata.applyResume(approval("a1", 1), null, 1)
        metadata.applyResume(clarify("c1", 2), null, 2)
        assertEquals(2, metadata.pending.size)

        metadata.applyResume(buildJsonObject { }, null, 3)
        assertEquals(2, metadata.pending.size)

        metadata.applyResume(
            buildJsonObject { put("pending_approval", JsonNull) },
            null,
            4,
        )
        assertEquals(listOf(GatewayPendingKind.CLARIFY), metadata.pending.map { it.kind })

        metadata.applyResume(
            buildJsonObject { put("pending_clarify", JsonNull) },
            null,
            5,
        )
        assertTrue(metadata.pending.isEmpty())
    }

    @Test
    fun choicesCapAndResolve() {
        val metadata = GatewayPendingMetadata()
        metadata.applyResume(
            approval("a1", 1, (0 until 70).map { "choice-$it" }),
            null,
            1,
        )
        assertEquals(
            GatewayPendingMetadata.CHOICE_LIMIT,
            metadata.pending.first().choices.size,
        )

        metadata.applyResume(clarify("c1", 2), null, 2)
        metadata.resolve("a1", "s1")
        assertEquals(listOf("c1"), metadata.pending.map { it.id })
        metadata.resolveAll(GatewayPendingKind.CLARIFY, "s1")
        assertTrue(metadata.pending.isEmpty())
    }

    @Test
    fun jsonRoundTrip() {
        val metadata = GatewayPendingMetadata()
        metadata.upsertRoute(
            storedId = "stored",
            runtimeId = "runtime",
            profile = "p",
            nowMs = 5,
        )
        metadata.applyResume(approval("a1", 1), "p", 1)
        val decoded = GatewayPendingMetadata.fromJson(metadata.toJson())
        assertEquals(metadata.routes, decoded.routes)
        assertEquals(metadata.pending, decoded.pending)
    }
}
