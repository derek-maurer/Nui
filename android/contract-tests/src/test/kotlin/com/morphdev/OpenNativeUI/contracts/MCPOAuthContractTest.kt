package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.NuiError
import com.morphdev.OpenNativeUI.core.backends.mcp.MCPOAuthClient
import com.morphdev.OpenNativeUI.core.backends.mcp.MCPOAuthGrant
import com.morphdev.OpenNativeUI.core.backends.mcp.MCPOAuthPending
import com.morphdev.OpenNativeUI.core.backends.mcp.MCPOAuthToken
import com.morphdev.OpenNativeUI.core.connections.AccountScope
import com.morphdev.OpenNativeUI.core.connections.CredentialVault
import com.morphdev.OpenNativeUI.core.connections.InMemorySecretStore
import com.sun.net.httpserver.HttpExchange
import com.sun.net.httpserver.HttpServer
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.net.InetSocketAddress
import java.net.URI
import java.net.URLDecoder

class MCPOAuthContractTest {
    private lateinit var server: HttpServer
    private var tokenBody: String? = null

    @Before
    fun setUp() {
        server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/") { exchange -> route(exchange) }
        server.start()
    }

    @After
    fun tearDown() {
        server.stop(0)
    }

    private val baseUrl: String get() = "http://127.0.0.1:${server.address.port}"

    @Test
    fun discoveryRegistrationAuthorizationExchangeAndRefresh() = runBlocking {
        val client = MCPOAuthClient(
            endpointUrl = "$baseUrl/mcp",
            redirectUri = "https://app.test/mcp-auth",
            now = { 1_000_000 },
        )
        val discovery = client.discover()
        assertEquals("$baseUrl/mcp", discovery.protectedResource.resource)
        assertEquals(baseUrl, discovery.authorizationServer.issuer)
        assertEquals("read write", discovery.scope)
        assertTrue(discovery.authorizationServer.responseIssSupported)

        val clientId = client.register(discovery)
        assertEquals("client-1", clientId)

        val verifier = "v".repeat(48)
        val authorization = client.authorizationRequest(
            discovery = discovery,
            clientId = clientId,
            state = "state-1",
            verifier = verifier,
        )
        val query = URI(authorization.url).rawQuery.split("&").associate { part ->
            val pieces = part.split("=", limit = 2)
            pieces[0] to URLDecoder.decode(pieces.getOrElse(1) { "" }, "UTF-8")
        }
        assertEquals("code", query["response_type"])
        assertEquals("S256", query["code_challenge_method"])
        assertEquals("$baseUrl/mcp", query["resource"])
        assertEquals("read write", query["scope"])
        assertEquals("state-1", query["state"])
        assertTrue(query.containsKey("code_challenge"))
        assertEquals("state-1", authorization.pending.state)

        val callback = "https://app.test/mcp-auth?code=code-1&state=state-1&iss=${baseUrl.replace(":", "%3A").replace("/", "%2F")}"
        val code = client.handleCallback(
            callback = callback,
            pending = authorization.pending,
            expectedIssuer = baseUrl,
            issuerRequired = true,
        )
        assertEquals("code-1", code)

        val token = client.exchange(
            discovery = discovery,
            clientId = clientId,
            code = code,
            verifier = verifier,
        )
        assertEquals("access-1", token.accessToken)
        assertEquals(4_600_000L, token.expiresAtMillis)
        assertTrue(tokenBody!!.contains("code_verifier=$verifier"))
        assertTrue(tokenBody!!.contains("code=code-1"))

        val refreshed = client.refresh(
            discovery = discovery,
            clientId = clientId,
            refreshToken = token.refreshToken!!,
        )
        assertEquals("access-2", refreshed.accessToken)
        assertEquals("refresh-1", refreshed.refreshToken)

        try {
            client.handleCallback(
                callback = "https://app.test/mcp-auth?code=code-1&state=wrong",
                pending = authorization.pending,
                expectedIssuer = baseUrl,
                issuerRequired = true,
            )
            throw AssertionError("Expected state rejection")
        } catch (_: NuiError.InvalidConfiguration) {
            // expected
        }
    }

    @Test
    fun grantAndPendingStorageRoundTrip() {
        val vault = CredentialVault(InMemorySecretStore())
        val scope = AccountScope("connection-1", "account-1")
        val token = MCPOAuthToken(
            accessToken = "access",
            refreshToken = "refresh",
            expiresAtMillis = 123,
            scope = "read",
        )
        val grant = MCPOAuthGrant(
            clientId = "client",
            issuer = "https://auth.test",
            tokenEndpoint = "https://auth.test/token",
            resource = "https://mcp.test/mcp",
            redirectUri = "https://app.test/mcp-auth",
            token = token,
        )
        vault.saveMCPOAuthGrant(scope, "server-1", grant)
        assertEquals(grant, vault.loadMCPOAuthGrant(scope, "server-1"))
        vault.deleteMCPOAuthGrant(scope, "server-1")
        assertEquals(null, vault.loadMCPOAuthGrant(scope, "server-1"))

        val pending = MCPOAuthPending(
            state = "state",
            verifier = "verifier",
            clientId = "client",
            issuer = "https://auth.test",
            resource = "https://mcp.test/mcp",
            redirectUri = "https://app.test/mcp-auth",
        )
        vault.saveMCPOAuthPending(scope, "server-1", pending)
        assertEquals(pending, vault.loadMCPOAuthPending(scope, "server-1"))
        vault.deleteMCPOAuthPending(scope, "server-1")
        assertEquals(null, vault.loadMCPOAuthPending(scope, "server-1"))
    }

    private fun route(exchange: HttpExchange) {
        val path = exchange.requestURI.path
        when (path) {
            "/mcp" -> {
                val challenge = "Bearer resource_metadata=\"$baseUrl/.well-known/oauth-protected-resource/mcp\", scope=\"read write\""
                exchange.responseHeaders.add("WWW-Authenticate", challenge)
                exchange.sendResponseHeaders(401, -1)
                exchange.close()
            }

            "/.well-known/oauth-protected-resource/mcp" -> respond(
                exchange,
                """{"resource":"$baseUrl/mcp","authorization_servers":["$baseUrl"],"scopes_supported":["read","write"]}""",
            )

            "/.well-known/oauth-authorization-server" -> respond(
                exchange,
                """
                {"issuer":"$baseUrl",
                 "authorization_endpoint":"$baseUrl/authorize",
                 "token_endpoint":"$baseUrl/token",
                 "registration_endpoint":"$baseUrl/register",
                 "code_challenge_methods_supported":["S256"],
                 "token_endpoint_auth_methods_supported":["none"],
                 "authorization_response_iss_parameter_supported":true}
                """.trimIndent(),
            )

            "/register" -> respond(exchange, """{"client_id":"client-1"}""")

            "/token" -> {
                tokenBody = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
                val isRefresh = tokenBody!!.contains("grant_type=refresh_token")
                if (isRefresh) {
                    respond(
                        exchange,
                        """{"access_token":"access-2","token_type":"Bearer","expires_in":3600}""",
                    )
                } else {
                    respond(
                        exchange,
                        """{"access_token":"access-1","refresh_token":"refresh-1","token_type":"Bearer","expires_in":3600,"scope":"read"}""",
                    )
                }
            }

            else -> {
                exchange.sendResponseHeaders(404, -1)
                exchange.close()
            }
        }
    }

    private fun respond(exchange: HttpExchange, json: String) {
        exchange.responseHeaders.add("Content-Type", "application/json")
        exchange.sendResponseHeaders(200, json.length.toLong())
        exchange.responseBody.write(json.toByteArray())
        exchange.close()
    }
}
