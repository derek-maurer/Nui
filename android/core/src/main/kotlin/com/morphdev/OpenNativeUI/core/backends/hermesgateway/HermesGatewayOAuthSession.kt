package com.morphdev.OpenNativeUI.core.backends.hermesgateway

import java.net.URLDecoder
import java.util.UUID

/** Discovery → authorization → callback exchange → secure grant storage → refresh. */
class HermesGatewayOAuthSession(
    private val baseUrl: String,
    private val redirectUri: String,
    private val clientId: String,
    private val connectionId: String,
    private val store: HermesGatewayOAuthStore,
    private val client: HermesGatewayOAuthClient = HermesGatewayOAuthClient(),
    private val now: () -> Long = { System.currentTimeMillis() },
) {
    private data class Pending(
        val metadata: HermesGatewayOAuthMetadata,
        val verifier: String,
        val state: String,
    )

    private var pending: Pending? = null

    suspend fun start(): String {
        val metadata = client.discover(baseUrl)
        val verifier = HermesGatewayOAuthClient.codeVerifier()
        val state = UUID.randomUUID().toString().lowercase()
        val url = client.authorizationUrl(
            metadata = metadata,
            clientId = clientId,
            redirectUri = redirectUri,
            state = state,
            codeVerifier = verifier,
            scopes = listOf("gateway"),
        )
        pending = Pending(metadata, verifier, state)
        return url
    }

    suspend fun complete(callback: String): HermesGatewayOAuthGrant {
        val params = parseQuery(callback)
        val code = params["code"] ?: throw HermesGatewayOAuthException(
            "The OAuth callback is missing the code.",
        )
        val state = params["state"] ?: throw HermesGatewayOAuthException(
            "The OAuth callback is missing the state.",
        )
        val current = pending ?: throw HermesGatewayOAuthException(
            "The OAuth session is no longer pending.",
        )
        pending = null
        val tokens = client.exchange(
            metadata = current.metadata,
            clientId = clientId,
            redirectUri = redirectUri,
            code = code,
            codeVerifier = current.verifier,
            state = state,
            expectedState = current.state,
            nowMs = now(),
        )
        val grant = HermesGatewayOAuthGrant(
            issuer = current.metadata.issuer,
            clientId = clientId,
            redirectUri = redirectUri,
            scope = "gateway",
            tokenEndpoint = current.metadata.tokenEndpoint,
            tokens = tokens,
        )
        store.save(connectionId, grant)
        return grant
    }

    /** Returns a usable access token, refreshing and persisting when expired. */
    suspend fun validAccessToken(): String? {
        val grant = store.load(connectionId) ?: return null
        if (!HermesGatewayOAuthClient.isExpired(grant.tokens, now())) {
            return grant.tokens.accessToken
        }
        val refreshToken = grant.tokens.refreshToken ?: return null
        val refreshed = client.refresh(
            metadata = HermesGatewayOAuthMetadata(
                issuer = grant.issuer,
                authorizationEndpoint = "",
                tokenEndpoint = grant.tokenEndpoint ?: (grant.issuer + "/token"),
            ),
            clientId = grant.clientId,
            refreshToken = refreshToken,
            nowMs = now(),
        )
        store.save(
            connectionId,
            grant.copy(tokens = refreshed),
        )
        return refreshed.accessToken
    }

    private fun parseQuery(callback: String): Map<String, String> {
        val query = callback.substringAfter('?', "")
        if (query.isEmpty()) return emptyMap()
        return query.split('&').mapNotNull { pair ->
            val index = pair.indexOf('=')
            if (index <= 0) return@mapNotNull null
            URLDecoder.decode(pair.substring(0, index), "UTF-8") to
                URLDecoder.decode(pair.substring(index + 1), "UTF-8")
        }.toMap()
    }
}
