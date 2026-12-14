package com.morphdev.OpenNativeUI.core.backends.mcp

import com.morphdev.OpenNativeUI.core.NuiError
import com.morphdev.OpenNativeUI.core.NuiJson
import com.morphdev.OpenNativeUI.core.connections.ConnectionValidator
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.net.URI
import java.net.URLEncoder
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import java.util.concurrent.TimeUnit

data class MCPOAuthProtectedResource(
    val resource: String,
    val authorizationServers: List<String>,
    val scopes: List<String>,
    val raw: JsonObject,
)

data class MCPOAuthAuthorizationServer(
    val issuer: String,
    val authorizationEndpoint: String,
    val tokenEndpoint: String,
    val registrationEndpoint: String?,
    val codeChallengeMethods: List<String>,
    val tokenAuthMethods: List<String>,
    val responseIssSupported: Boolean,
    val raw: JsonObject,
)

data class MCPOAuthDiscovery(
    val endpoint: String,
    val protectedResource: MCPOAuthProtectedResource,
    val authorizationServer: MCPOAuthAuthorizationServer,
    val scope: String?,
)

@Serializable
data class MCPOAuthToken(
    val accessToken: String,
    val refreshToken: String? = null,
    val tokenType: String = "Bearer",
    val expiresAtMillis: Long? = null,
    val scope: String? = null,
)

@Serializable
data class MCPOAuthGrant(
    val clientId: String,
    val issuer: String,
    val tokenEndpoint: String,
    val resource: String,
    val redirectUri: String,
    val token: MCPOAuthToken,
)

@Serializable
data class MCPOAuthPending(
    val state: String,
    val verifier: String,
    val clientId: String,
    val issuer: String,
    val resource: String,
    val redirectUri: String,
)

data class MCPOAuthAuthorizationRequest(
    val url: String,
    val pending: MCPOAuthPending,
    val scope: String?,
)

class MCPOAuthClient(
    endpointUrl: String,
    private val redirectUri: String,
    private val httpClient: OkHttpClient = defaultClient(),
    private val now: () -> Long = { System.currentTimeMillis() },
) {
    private val endpoint: String = ConnectionValidator.normalizedBaseUrl(endpointUrl).also { normalized ->
        val uri = URI(normalized)
        if (uri.scheme == "http" && !DirectMCPClient.isLoopback(uri.host)) {
            throw NuiError.InvalidConfiguration(
                "Credentialed MCP endpoints must use HTTPS outside loopback.",
            )
        }
        if (URI(redirectUri).scheme == null) {
            throw NuiError.InvalidConfiguration("The MCP OAuth redirect URI is invalid.")
        }
    }

    suspend fun discover(): MCPOAuthDiscovery {
        val (challenge, scope) = challengeMetadata()
        val resource = fetchProtectedResource(challenge)
        if (!sameOrigin(resource.resource, endpoint) ||
            !(URI(resource.resource).path.isNullOrEmpty() || URI(resource.resource).path == URI(endpoint).path)
        ) {
            throw NuiError.Decoding("The MCP protected resource does not match the endpoint.")
        }
        val issuer = resource.authorizationServers.firstOrNull()
            ?: throw NuiError.Decoding("The MCP resource has no authorization server.")
        val server = fetchAuthorizationServer(issuer)
        return MCPOAuthDiscovery(endpoint, resource, server, scope)
    }

    suspend fun register(
        discovery: MCPOAuthDiscovery,
        redirectUri: String = this.redirectUri,
    ): String {
        val registration = discovery.authorizationServer.registrationEndpoint
            ?: throw NuiError.InvalidConfiguration(
                "This MCP authorization server does not support dynamic registration.",
            )
        requireSecure(registration)
        val body = buildJsonObject {
            put("client_name", "OpenNativeUI")
            put("redirect_uris", JsonArray(listOf(JsonPrimitive(redirectUri))))
            put("grant_types", JsonArray(listOf(JsonPrimitive("authorization_code"), JsonPrimitive("refresh_token"))))
            put("response_types", JsonArray(listOf(JsonPrimitive("code"))))
            put("application_type", "native")
            put("token_endpoint_auth_method", "none")
        }
        val data = postJson(registration, body)
        return data["client_id"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotEmpty() }
            ?: throw NuiError.Decoding("The MCP registration response is missing a client ID.")
    }

    fun authorizationRequest(
        discovery: MCPOAuthDiscovery,
        clientId: String,
        state: String? = null,
        verifier: String? = null,
        scope: String? = null,
    ): MCPOAuthAuthorizationRequest {
        val resolvedState = state ?: randomBase64Url(32)
        val resolvedVerifier = verifier ?: randomBase64Url(48)
        if (resolvedVerifier.length !in 43..128) {
            throw NuiError.InvalidConfiguration("The PKCE verifier length is invalid.")
        }
        val challenge = pkceChallenge(resolvedVerifier)
        val resolvedScope = scope ?: discovery.scope
        val authorization = URI(discovery.authorizationServer.authorizationEndpoint)
        val query = buildList {
            authorization.rawQuery?.split("&")?.filter { it.isNotEmpty() }?.let { addAll(it) }
            add("response_type=code")
            add("client_id=${encode(clientId)}")
            add("redirect_uri=${encode(redirectUri)}")
            add("code_challenge=${encode(challenge)}")
            add("code_challenge_method=S256")
            add("state=${encode(resolvedState)}")
            add("resource=${encode(discovery.protectedResource.resource)}")
            if (!resolvedScope.isNullOrBlank()) add("scope=${encode(resolvedScope)}")
        }
        val url = buildString {
            append(authorization.scheme)
            append("://")
            append(authorization.authority)
            append(authorization.path.orEmpty())
            append("?")
            append(query.joinToString("&"))
        }
        return MCPOAuthAuthorizationRequest(
            url = url,
            pending = MCPOAuthPending(
                state = resolvedState,
                verifier = resolvedVerifier,
                clientId = clientId,
                issuer = discovery.authorizationServer.issuer,
                resource = discovery.protectedResource.resource,
                redirectUri = redirectUri,
            ),
            scope = resolvedScope,
        )
    }

    fun handleCallback(
        callback: String,
        pending: MCPOAuthPending,
        expectedIssuer: String?,
        issuerRequired: Boolean,
    ): String {
        val callbackUri = runCatching { URI(callback) }
            .getOrElse { throw NuiError.InvalidConfiguration("The MCP callback URL is invalid.") }
        val target = URI(pending.redirectUri)
        if (!sameCallbackTarget(callbackUri, target)) {
            throw NuiError.InvalidConfiguration("The MCP callback does not match the redirect URI.")
        }
        val params = parseQuery(callbackUri.rawQuery)
        if (params["state"] != pending.state) {
            throw NuiError.InvalidConfiguration("The MCP OAuth state did not match.")
        }
        if (issuerRequired && params["iss"] != expectedIssuer) {
            throw NuiError.InvalidConfiguration("The MCP OAuth issuer did not match.")
        }
        val code = params["code"]
        if (code.isNullOrEmpty() || code.length > 4_096 || code.any { it == '\r' || it == '\n' }) {
            throw NuiError.InvalidConfiguration("The MCP OAuth code is invalid.")
        }
        return code
    }

    suspend fun exchange(
        discovery: MCPOAuthDiscovery,
        clientId: String,
        code: String,
        verifier: String,
        redirectUri: String = this.redirectUri,
    ): MCPOAuthToken = tokenRequest(
        discovery.authorizationServer.tokenEndpoint,
        listOf(
            "grant_type" to "authorization_code",
            "code" to code,
            "redirect_uri" to redirectUri,
            "client_id" to clientId,
            "code_verifier" to verifier,
            "resource" to discovery.protectedResource.resource,
        ),
    )

    suspend fun refresh(
        discovery: MCPOAuthDiscovery,
        clientId: String,
        refreshToken: String,
    ): MCPOAuthToken {
        val token = tokenRequest(
            discovery.authorizationServer.tokenEndpoint,
            listOf(
                "grant_type" to "refresh_token",
                "refresh_token" to refreshToken,
                "client_id" to clientId,
                "resource" to discovery.protectedResource.resource,
            ),
        )
        return token.copy(refreshToken = token.refreshToken ?: refreshToken)
    }

    fun needsRefresh(token: MCPOAuthToken, nowMillis: Long = now()): Boolean =
        token.expiresAtMillis?.let { it <= nowMillis + 60_000 } ?: false

    private suspend fun challengeMetadata(): Pair<String?, String?> {
        val body = buildJsonObject {
            put("jsonrpc", "2.0")
            put("id", 1)
            put("method", "initialize")
            put(
                "params",
                buildJsonObject {
                    put("protocolVersion", "2025-03-26")
                    put("capabilities", buildJsonObject {})
                    put(
                        "clientInfo",
                        buildJsonObject {
                            put("name", "OpenNativeUI")
                            put("version", "1.0")
                        },
                    )
                },
            )
        }
        val request = Request.Builder()
            .url(endpoint)
            .post(body.toString().toRequestBody(JSON_MEDIA))
            .header("Accept", "application/json, text/event-stream")
            .build()
        val response = httpClient.newCall(request).execute()
        response.use {
            if (it.code != 401 && it.code != 403) return (null to null)
            return parseChallenge(it.header("WWW-Authenticate"))
        }
    }

    private suspend fun fetchProtectedResource(challenge: String?): MCPOAuthProtectedResource {
        val candidates = mutableListOf<String>()
        challenge?.let { candidates.add(it) }
        val origin = origin(endpoint)
        val path = URI(endpoint).path.orEmpty()
        if (path.isNotEmpty() && path != "/") {
            candidates.add("$origin/.well-known/oauth-protected-resource$path")
        }
        candidates.add("$origin/.well-known/oauth-protected-resource")
        for (candidate in candidates) {
            val data = runCatching { getJson(candidate) }.getOrNull() ?: continue
            val resource = data["resource"]?.jsonPrimitive?.contentOrNull ?: continue
            val servers = (data["authorization_servers"] as? JsonArray)
                ?.mapNotNull { it.jsonPrimitive.contentOrNull } ?: continue
            if (servers.isEmpty()) continue
            return MCPOAuthProtectedResource(
                resource = resource,
                authorizationServers = servers,
                scopes = (data["scopes_supported"] as? JsonArray)
                    ?.mapNotNull { it.jsonPrimitive.contentOrNull } ?: emptyList(),
                raw = data,
            )
        }
        throw NuiError.Decoding("The MCP protected-resource metadata could not be discovered.")
    }

    private suspend fun fetchAuthorizationServer(issuer: String): MCPOAuthAuthorizationServer {
        requireSecure(issuer)
        val origin = origin(issuer)
        val issuerPath = URI(issuer).path.orEmpty().let { if (it == "/") "" else it }
        val candidates = listOf(
            "$origin/.well-known/oauth-authorization-server$issuerPath",
            "$origin/.well-known/openid-configuration$issuerPath",
            "$origin$issuerPath/.well-known/openid-configuration",
            "$origin$issuerPath/.well-known/oauth-authorization-server",
        )
        for (candidate in candidates) {
            val data = runCatching { getJson(candidate) }.getOrNull() ?: continue
            if (data["issuer"]?.jsonPrimitive?.contentOrNull != issuer) continue
            val auth = data["authorization_endpoint"]?.jsonPrimitive?.contentOrNull ?: continue
            val token = data["token_endpoint"]?.jsonPrimitive?.contentOrNull ?: continue
            val methods = (data["code_challenge_methods_supported"] as? JsonArray)
                ?.mapNotNull { it.jsonPrimitive.contentOrNull } ?: emptyList()
            if ("S256" !in methods) {
                throw NuiError.InvalidConfiguration(
                    "The MCP authorization server does not advertise PKCE S256.",
                )
            }
            val tokenAuth = (data["token_endpoint_auth_methods_supported"] as? JsonArray)
                ?.mapNotNull { it.jsonPrimitive.contentOrNull } ?: emptyList()
            if (tokenAuth.isNotEmpty() && "none" !in tokenAuth) {
                throw NuiError.InvalidConfiguration(
                    "The MCP authorization server requires confidential-client auth.",
                )
            }
            val registration = data["registration_endpoint"]?.jsonPrimitive?.contentOrNull
            if (registration != null) requireSecure(registration)
            return MCPOAuthAuthorizationServer(
                issuer = issuer,
                authorizationEndpoint = auth,
                tokenEndpoint = token,
                registrationEndpoint = registration,
                codeChallengeMethods = methods,
                tokenAuthMethods = tokenAuth,
                responseIssSupported = data["authorization_response_iss_parameter_supported"]
                    ?.jsonPrimitive?.contentOrNull?.toBooleanStrictOrNull() ?: false,
                raw = data,
            )
        }
        throw NuiError.Decoding("The MCP authorization-server metadata could not be discovered.")
    }

    private suspend fun tokenRequest(endpoint: String, fields: List<Pair<String, String>>): MCPOAuthToken {
        requireSecure(endpoint)
        val body = fields.joinToString("&") { (name, value) -> "$name=${encode(value)}" }
        val request = Request.Builder()
            .url(endpoint)
            .post(body.toRequestBody(FORM_MEDIA))
            .header("Accept", "application/json")
            .build()
        val response = try {
            httpClient.newCall(request).execute()
        } catch (_: java.io.IOException) {
            throw NuiError.Network("The MCP token endpoint could not be reached.")
        }
        response.use {
            if (it.code == 400) throw NuiError.Remote("MCP OAuth reconnect is required.", 400)
            if (it.code == 401 || it.code == 403) {
                throw NuiError.Unauthenticated("The MCP token endpoint rejected the request.")
            }
            if (!it.isSuccessful) {
                throw NuiError.Remote("The MCP token endpoint returned HTTP ${it.code}.", it.code)
            }
            val text = it.body?.string().orEmpty()
            if (text.toByteArray().size > 256 * 1_024) {
                throw NuiError.Decoding("The MCP token response is too large.")
            }
            val root = runCatching { Json.parseToJsonElement(text).jsonObject }
                .getOrElse { throw NuiError.Decoding("The MCP token response could not be read.") }
            val access = root["access_token"]?.jsonPrimitive?.contentOrNull
                ?.takeIf { it.isNotEmpty() }
                ?: throw NuiError.Decoding("The MCP token response is missing an access token.")
            val expiresIn = root["expires_in"]?.jsonPrimitive?.contentOrNull?.toLongOrNull()
            if (expiresIn != null && (expiresIn <= 0 || expiresIn > 315_360_000)) {
                throw NuiError.Decoding("The MCP token expiry is invalid.")
            }
            return MCPOAuthToken(
                accessToken = access,
                refreshToken = root["refresh_token"]?.jsonPrimitive?.contentOrNull,
                tokenType = root["token_type"]?.jsonPrimitive?.contentOrNull ?: "Bearer",
                expiresAtMillis = expiresIn?.let { now() + it * 1_000 },
                scope = root["scope"]?.jsonPrimitive?.contentOrNull,
            )
        }
    }

    private suspend fun getJson(url: String): JsonObject {
        requireSecure(url)
        val request = Request.Builder()
            .url(url)
            .header("Accept", "application/json")
            .build()
        val response = try {
            httpClient.newCall(request).execute()
        } catch (_: java.io.IOException) {
            throw NuiError.Network("The MCP metadata endpoint could not be reached.")
        }
        response.use {
            if (it.code in 300..399) {
                throw NuiError.Remote("The MCP metadata endpoint redirected.", it.code)
            }
            if (!it.isSuccessful) {
                throw NuiError.Remote("The MCP metadata request failed.", it.code)
            }
            val text = it.body?.string().orEmpty()
            if (text.toByteArray().size > 256 * 1_024) {
                throw NuiError.Decoding("The MCP metadata is too large.")
            }
            return runCatching { Json.parseToJsonElement(text).jsonObject }
                .getOrElse { throw NuiError.Decoding("The MCP metadata could not be read.") }
        }
    }

    private suspend fun postJson(url: String, body: JsonObject): JsonObject {
        requireSecure(url)
        val request = Request.Builder()
            .url(url)
            .post(body.toString().toRequestBody(JSON_MEDIA))
            .header("Accept", "application/json")
            .build()
        val response = try {
            httpClient.newCall(request).execute()
        } catch (_: java.io.IOException) {
            throw NuiError.Network("The MCP registration endpoint could not be reached.")
        }
        response.use {
            if (!it.isSuccessful) {
                throw NuiError.Remote("The MCP registration request failed.", it.code)
            }
            val text = it.body?.string().orEmpty()
            return runCatching { Json.parseToJsonElement(text).jsonObject }
                .getOrElse { throw NuiError.Decoding("The MCP registration response could not be read.") }
        }
    }

    private fun requireSecure(value: String) {
        val uri = runCatching { URI(value) }.getOrNull()
            ?: throw NuiError.InvalidConfiguration("The MCP OAuth URL is invalid.")
        if (uri.scheme == "https") return
        if (uri.scheme == "http" && DirectMCPClient.isLoopback(uri.host)) return
        throw NuiError.InvalidConfiguration("MCP OAuth endpoints must use HTTPS outside loopback.")
    }

    private fun origin(value: String): String {
        val uri = URI(value)
        val port = if (uri.port == -1) "" else ":${uri.port}"
        return "${uri.scheme}://${uri.host}$port"
    }

    private fun sameOrigin(lhs: String, rhs: String): Boolean {
        val a = URI(lhs)
        val b = URI(rhs)
        return a.scheme == b.scheme && a.host == b.host && effectivePort(a) == effectivePort(b)
    }

    private fun sameCallbackTarget(a: URI, b: URI): Boolean =
        a.scheme.equals(b.scheme, ignoreCase = true) &&
            a.host.orEmpty().equals(b.host.orEmpty(), ignoreCase = true) &&
            effectivePort(a) == effectivePort(b) &&
            (a.path.orEmpty().ifEmpty { "/" } == b.path.orEmpty().ifEmpty { "/" })

    private fun effectivePort(uri: URI): Int =
        if (uri.port != -1) uri.port else if (uri.scheme == "https") 443 else 80

    private fun parseQuery(raw: String?): Map<String, String> =
        raw.orEmpty().split("&").filter { it.isNotEmpty() }.mapNotNull { pair ->
            val parts = pair.split("=", limit = 2)
            val name = decode(parts[0]) ?: return@mapNotNull null
            name to (parts.getOrNull(1)?.let { decode(it) } ?: "")
        }.toMap()

    private fun decode(value: String): String? =
        runCatching { java.net.URLDecoder.decode(value, "UTF-8") }.getOrNull()

    private fun encode(value: String): String =
        URLEncoder.encode(value, "UTF-8").replace("+", "%20")

    companion object {
        private val JSON_MEDIA = "application/json".toMediaType()
        private val FORM_MEDIA = "application/x-www-form-urlencoded".toMediaType()

        fun defaultClient(): OkHttpClient = OkHttpClient.Builder()
            .followRedirects(false)
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(15, TimeUnit.SECONDS)
            .build()

        fun parseChallenge(header: String?): Pair<String?, String?> {
            if (header == null) return null to null
            val value = header.trim()
            if (!value.lowercase().startsWith("bearer ")) return null to null
            var metadata: String? = null
            var scope: String? = null
            splitParams(value.drop("Bearer ".length)).forEach { part ->
                val pieces = part.split("=", limit = 2)
                if (pieces.size != 2) return@forEach
                val name = pieces[0].trim().lowercase()
                var valuePart = pieces[1].trim()
                if (valuePart.startsWith("\"") && valuePart.endsWith("\"") && valuePart.length >= 2) {
                    valuePart = valuePart.substring(1, valuePart.length - 1)
                }
                if (name == "resource_metadata") metadata = valuePart
                if (name == "scope") scope = valuePart
            }
            return metadata to scope
        }

        private fun splitParams(value: String): List<String> {
            val parts = mutableListOf<String>()
            var current = StringBuilder()
            var quoted = false
            value.forEach { character ->
                if (character == '"') quoted = !quoted
                if (character == ',' && !quoted) {
                    parts.add(current.toString().trim())
                    current = StringBuilder()
                } else {
                    current.append(character)
                }
            }
            if (current.toString().trim().isNotEmpty()) parts.add(current.toString().trim())
            return parts
        }

        fun randomBase64Url(byteCount: Int): String {
            val bytes = ByteArray(byteCount)
            SecureRandom().nextBytes(bytes)
            return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
        }

        fun pkceChallenge(verifier: String): String {
            val digest = MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray())
            return Base64.getUrlEncoder().withoutPadding().encodeToString(digest)
        }
    }
}
