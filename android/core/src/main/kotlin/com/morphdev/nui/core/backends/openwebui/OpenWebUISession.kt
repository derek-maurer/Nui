package com.morphdev.nui.core.backends.openwebui

import com.morphdev.nui.core.NuiJson
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import java.security.MessageDigest
import java.util.Base64

/**
 * Whether a stored credential can be exchanged for a renewable native session.
 * Older servers and API keys cannot use `/api/v1/auths/sessions`.
 */
fun isUpgradeableOpenWebUISessionToken(token: String): Boolean {
    if (token.isEmpty() || token.startsWith("sk-")) return false
    val parts = token.split('.')
    if (parts.size != 3) return false
    val encoded = parts[1].replace('-', '+').replace('_', '/')
    val padded = encoded + "=".repeat((4 - encoded.length % 4) % 4)
    return try {
        val decoded = Base64.getDecoder().decode(padded)
        val payload = NuiJson.parseToJsonElement(String(decoded, Charsets.UTF_8)) as? JsonObject
        val sessionId = payload?.get("sid")?.jsonPrimitive?.contentOrNull
        !sessionId.isNullOrEmpty()
    } catch (_: Exception) {
        false
    }
}

/** Credentials for a renewable Open WebUI human session. */
data class OpenWebUISessionCredentials(
    val token: String,
    val refreshToken: String? = null,
    val expiresAt: Long? = null,
    val refreshExpiresAt: Long? = null,
    val sessionId: String? = null,
)

class OpenWebUISessionState(
    initialToken: String?,
    refreshToken: String?,
    expiresAt: Long?,
    refreshExpiresAt: Long?,
    sessionId: String?,
) {
    @Volatile
    var token: String? = initialToken
        private set

    @Volatile
    private var refreshToken: String? = refreshToken

    @Volatile
    private var expiresAt: Long? = expiresAt

    @Volatile
    private var refreshExpiresAt: Long? = refreshExpiresAt

    @Volatile
    private var sessionId: String? = sessionId

    private val refreshMutex = Mutex()

    fun snapshot(): OpenWebUISessionCredentials = OpenWebUISessionCredentials(
        token = token.orEmpty(),
        refreshToken = refreshToken,
        expiresAt = expiresAt,
        refreshExpiresAt = refreshExpiresAt,
        sessionId = sessionId,
    )

    fun needsRefresh(nowSeconds: Long): Boolean {
        val expiry = expiresAt ?: return false
        return !refreshToken.isNullOrEmpty() && expiry <= nowSeconds + ACCESS_REFRESH_WINDOW_SECONDS
    }

    fun apply(credentials: OpenWebUISessionCredentials) {
        token = credentials.token
        if (!credentials.refreshToken.isNullOrEmpty()) {
            refreshToken = credentials.refreshToken
        }
        credentials.expiresAt?.let { expiresAt = it }
        credentials.refreshExpiresAt?.let { refreshExpiresAt = it }
        credentials.sessionId?.let { sessionId = it }
    }

    /**
     * Rotates the session at most once at a time. Callers that observed an old
     * access token share the in-flight refresh or reuse the newer token.
     */
    suspend fun refresh(
        failedToken: String?,
        perform: suspend (String, String) -> OpenWebUISessionCredentials,
    ): OpenWebUISessionCredentials? = refreshMutex.withLock {
        val currentToken = token
        if (failedToken != null &&
            !currentToken.isNullOrEmpty() &&
            currentToken != failedToken
        ) {
            return@withLock snapshot()
        }
        val storedRefresh = refreshToken?.takeIf { it.isNotEmpty() } ?: return@withLock null
        // Derive one request_id from the refresh token itself so retries after
        // a lost response reuse it even across app restarts. Open WebUI
        // replays the rotated credentials for a retried request_id, while a
        // different one is treated as replay and revokes the session.
        val requestId = refreshRequestIdFor(storedRefresh)
        val updated = perform(storedRefresh, requestId)
        apply(updated)
        updated
    }

    private companion object {
        const val ACCESS_REFRESH_WINDOW_SECONDS = 30L

        fun refreshRequestIdFor(refreshToken: String): String {
            val digest = MessageDigest.getInstance("SHA-256")
                .digest(refreshToken.toByteArray(Charsets.UTF_8))
            val bytes = digest.copyOf(16)
            bytes[6] = ((bytes[6].toInt() and 0x0F) or 0x40).toByte()
            bytes[8] = ((bytes[8].toInt() and 0x3F) or 0x80).toByte()
            val hex = bytes.joinToString("") { "%02x".format(it) }
            return "${hex.substring(0, 8)}-${hex.substring(8, 12)}-" +
                "${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}"
        }
    }
}
