package com.morphdev.nui.core.backends.openwebui

import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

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
        perform: suspend (String) -> OpenWebUISessionCredentials,
    ): OpenWebUISessionCredentials? = refreshMutex.withLock {
        val currentToken = token
        if (failedToken != null &&
            !currentToken.isNullOrEmpty() &&
            currentToken != failedToken
        ) {
            return@withLock snapshot()
        }
        val storedRefresh = refreshToken?.takeIf { it.isNotEmpty() } ?: return@withLock null
        val updated = perform(storedRefresh)
        apply(updated)
        updated
    }

    private companion object {
        const val ACCESS_REFRESH_WINDOW_SECONDS = 30L
    }
}
