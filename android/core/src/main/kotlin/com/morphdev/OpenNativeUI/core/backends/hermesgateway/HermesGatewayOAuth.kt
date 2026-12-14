package com.morphdev.OpenNativeUI.core.backends.hermesgateway

import com.morphdev.OpenNativeUI.core.connections.SecretStore
import com.morphdev.OpenNativeUI.core.connections.ConnectionValidator
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import okhttp3.FormBody
import okhttp3.OkHttpClient
import okhttp3.Request
import java.net.URI
import java.net.URLEncoder
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import java.util.concurrent.TimeUnit

data class HermesGatewayOAuthMetadata(
    val issuer: String,
    val authorizationEndpoint: String,
    val tokenEndpoint: String,
    val registrationEndpoint: String? = null,
)

data class HermesGatewayOAuthTokens(
    val accessToken: String,
    val refreshToken: String? = null,
    val tokenType: String = "Bearer",
    val expiresAtMs: Long? = null,
)

data class HermesGatewayOAuthGrant(
    val issuer: String,
    val clientId: String,
    val redirectUri: String,
    val scope: String? = null,
    val tokenEndpoint: String? = null,
    val tokens: HermesGatewayOAuthTokens,
) {
    fun toJson(): String = buildJsonObject {
        put("issuer", issuer)
        put("clientId", clientId)
        put("redirectUri", redirectUri)
        scope?.let { put("scope", it) }
        tokenEndpoint?.let { put("tokenEndpoint", it) }
        put(
            "tokens",
            buildJsonObject {
                put("accessToken", tokens.accessToken)
                tokens.refreshToken?.let { put("refreshToken", it) }
                put("tokenType", tokens.tokenType)
                tokens.expiresAtMs?.let { put("expiresAtMs", it) }
            },
        )
    }.toString()

    companion object {
        fun fromJson(text: String?): HermesGatewayOAuthGrant? {
            if (text.isNullOrBlank()) return null
            val root = runCatching { Json.parseToJsonElement(text).jsonObject }.getOrNull()
                ?: return null
            val tokens = root["tokens"] as? JsonObject ?: return null
            val access = tokens["accessToken"]?.jsonPrimitive?.contentOrNull ?: return null
            return HermesGatewayOAuthGrant(
                issuer = root["issuer"]?.jsonPrimitive?.contentOrNull ?: return null,
                clientId = root["clientId"]?.jsonPrimitive?.contentOrNull ?: return null,
                redirectUri = root["redirectUri"]?.jsonPrimitive?.contentOrNull ?: return null,
                scope = root["scope"]?.jsonPrimitive?.contentOrNull,
                tokenEndpoint = root["tokenEndpoint"]?.jsonPrimitive?.contentOrNull,
                tokens = HermesGatewayOAuthTokens(
                    accessToken = access,
                    refreshToken = tokens["refreshToken"]?.jsonPrimitive?.contentOrNull,
                    tokenType = tokens["tokenType"]?.jsonPrimitive?.contentOrNull ?: "Bearer",
                    expiresAtMs = tokens["expiresAtMs"]?.jsonPrimitive?.longOrNull,
                ),
            )
        }
    }
}

class HermesGatewayOAuthException(message: String) : Exception(message)

/** Native OAuth 2.1 PKCE client for the Hermes Desktop Gateway. */
class HermesGatewayOAuthClient(
    private val httpClient: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .build(),
) {
    suspend fun discover(baseUrl: String): HermesGatewayOAuthMetadata {
        val normalized = try {
            ConnectionValidator.normalizedBaseUrl(baseUrl)
        } catch (error: Exception) {
            throw HermesGatewayOAuthException("The gateway base URL is invalid.")
        }
        val candidates = listOf(
            "/.well-known/oauth-authorization-server",
            "/.well-known/openid-configuration",
        )
        var lastError: Exception? = null
        for (path in candidates) {
            try {
                val request = Request.Builder()
                    .url(normalized + path)
                    .header("Accept", "application/json")
                    .get()
                    .build()
                val response = withContext(Dispatchers.IO) { httpClient.newCall(request).execute() }
                response.use {
                    if (!it.isSuccessful) return@use
                    val body = it.body?.string() ?: return@use
                    val root = Json.parseToJsonElement(body).jsonObject
                    val issuer = root["issuer"]?.jsonPrimitive?.contentOrNull ?: return@use
                    if (!isValidIssuer(issuer, normalized)) {
                        throw HermesGatewayOAuthException(
                            "The authorization server issuer does not match the gateway.",
                        )
                    }
                    return HermesGatewayOAuthMetadata(
                        issuer = issuer,
                        authorizationEndpoint = root["authorization_endpoint"]
                            ?.jsonPrimitive?.contentOrNull ?: return@use,
                        tokenEndpoint = root["token_endpoint"]?.jsonPrimitive
                            ?.contentOrNull ?: return@use,
                        registrationEndpoint = root["registration_endpoint"]
                            ?.jsonPrimitive?.contentOrNull,
                    )
                }
            } catch (error: HermesGatewayOAuthException) {
                throw error
            } catch (error: Exception) {
                lastError = error
            }
        }
        throw HermesGatewayOAuthException(
            lastError?.message ?: "The gateway authorization server could not be discovered.",
        )
    }

    fun authorizationUrl(
        metadata: HermesGatewayOAuthMetadata,
        clientId: String,
        redirectUri: String,
        state: String,
        codeVerifier: String,
        scopes: List<String> = emptyList(),
    ): String {
        val separator = if (metadata.authorizationEndpoint.contains("?")) "&" else "?"
        val params = mutableListOf(
            "response_type=code",
            "client_id=${encode(clientId)}",
            "redirect_uri=${encode(redirectUri)}",
            "state=${encode(state)}",
            "code_challenge=${encode(codeChallenge(codeVerifier))}",
            "code_challenge_method=S256",
        )
        if (scopes.isNotEmpty()) {
            params.add("scope=${encode(scopes.joinToString(" "))}")
        }
        return metadata.authorizationEndpoint + separator + params.joinToString("&")
    }

    suspend fun exchange(
        metadata: HermesGatewayOAuthMetadata,
        clientId: String,
        redirectUri: String,
        code: String,
        codeVerifier: String,
        state: String,
        expectedState: String,
        nowMs: Long = System.currentTimeMillis(),
    ): HermesGatewayOAuthTokens {
        if (state != expectedState) {
            throw HermesGatewayOAuthException("The OAuth state did not match.")
        }
        return tokenRequest(
            endpoint = metadata.tokenEndpoint,
            form = listOf(
                "grant_type" to "authorization_code",
                "code" to code,
                "redirect_uri" to redirectUri,
                "client_id" to clientId,
                "code_verifier" to codeVerifier,
            ),
            previousRefreshToken = null,
            nowMs = nowMs,
        )
    }

    suspend fun refresh(
        metadata: HermesGatewayOAuthMetadata,
        clientId: String,
        refreshToken: String,
        nowMs: Long = System.currentTimeMillis(),
    ): HermesGatewayOAuthTokens = tokenRequest(
        endpoint = metadata.tokenEndpoint,
        form = listOf(
            "grant_type" to "refresh_token",
            "refresh_token" to refreshToken,
            "client_id" to clientId,
        ),
        previousRefreshToken = refreshToken,
        nowMs = nowMs,
    )

    private suspend fun tokenRequest(
        endpoint: String,
        form: List<Pair<String, String>>,
        previousRefreshToken: String?,
        nowMs: Long,
    ): HermesGatewayOAuthTokens {
        val builder = FormBody.Builder()
        form.forEach { (name, value) -> builder.add(name, value) }
        val request = Request.Builder()
            .url(endpoint)
            .header("Accept", "application/json")
            .post(builder.build())
            .build()
        val response = try {
            withContext(Dispatchers.IO) { httpClient.newCall(request).execute() }
        } catch (error: Exception) {
            throw HermesGatewayOAuthException("The token endpoint could not be reached.")
        }
        response.use {
            if (it.code == 400 || it.code == 401) {
                throw HermesGatewayOAuthException("The authorization grant was rejected.")
            }
            if (!it.isSuccessful) {
                throw HermesGatewayOAuthException("The token endpoint rejected the request.")
            }
            val body = it.body?.string()
                ?: throw HermesGatewayOAuthException("The token response was empty.")
            val root = runCatching { Json.parseToJsonElement(body).jsonObject }.getOrNull()
                ?: throw HermesGatewayOAuthException("The token response was invalid.")
            val access = root["access_token"]?.jsonPrimitive?.contentOrNull
                ?.takeIf { token -> token.isNotEmpty() }
                ?: throw HermesGatewayOAuthException("No access token was returned.")
            val expiresIn = root["expires_in"]?.jsonPrimitive?.longOrNull
            return HermesGatewayOAuthTokens(
                accessToken = access,
                refreshToken = root["refresh_token"]?.jsonPrimitive?.contentOrNull
                    ?: previousRefreshToken,
                tokenType = root["token_type"]?.jsonPrimitive?.contentOrNull ?: "Bearer",
                expiresAtMs = expiresIn?.let { nowMs + it * 1_000 },
            )
        }
    }

    companion object {
        fun isExpired(
            tokens: HermesGatewayOAuthTokens,
            nowMs: Long,
            leewayMs: Long = 60_000,
        ): Boolean {
            val expiresAt = tokens.expiresAtMs ?: return false
            return expiresAt - leewayMs <= nowMs
        }

        fun codeVerifier(): String {
            val bytes = ByteArray(64)
            SecureRandom().nextBytes(bytes)
            return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
        }

        fun codeChallenge(verifier: String): String {
            val digest = MessageDigest.getInstance("SHA-256")
                .digest(verifier.toByteArray(Charsets.UTF_8))
            return Base64.getUrlEncoder().withoutPadding().encodeToString(digest)
        }

        fun isValidIssuer(issuer: String, baseUrl: String): Boolean {
            val issuerUri = runCatching { URI(issuer) }.getOrNull() ?: return false
            val baseUri = runCatching { URI(baseUrl) }.getOrNull() ?: return false
            if (!issuerUri.scheme.equals(baseUri.scheme, ignoreCase = true)) return false
            if (!issuerUri.host.equals(baseUri.host, ignoreCase = true)) return false
            return effectivePort(issuerUri) == effectivePort(baseUri)
        }

        private fun effectivePort(uri: URI): Int = when {
            uri.port != -1 -> uri.port
            uri.scheme.equals("https", ignoreCase = true) -> 443
            uri.scheme.equals("http", ignoreCase = true) -> 80
            else -> -1
        }

        private fun encode(value: String): String =
            URLEncoder.encode(value, "UTF-8").replace("+", "%20")
    }
}

class HermesGatewayOAuthStore(private val store: SecretStore) {
    fun load(connectionId: String): HermesGatewayOAuthGrant? {
        val data = store.read(key(connectionId)) ?: return null
        return HermesGatewayOAuthGrant.fromJson(String(data, Charsets.UTF_8))
    }

    fun save(connectionId: String, grant: HermesGatewayOAuthGrant) {
        store.write(key(connectionId), grant.toJson().toByteArray(Charsets.UTF_8))
    }

    fun delete(connectionId: String) {
        store.delete(key(connectionId))
    }

    private fun key(connectionId: String): String =
        "hermes-gateway-oauth-grant-v1.$connectionId"
}
