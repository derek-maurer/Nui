package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.backends.hermesgateway.HermesGatewayOAuthClient
import com.morphdev.OpenNativeUI.core.backends.hermesgateway.HermesGatewayOAuthException
import com.morphdev.OpenNativeUI.core.backends.hermesgateway.HermesGatewayOAuthGrant
import com.morphdev.OpenNativeUI.core.backends.hermesgateway.HermesGatewayOAuthMetadata
import com.morphdev.OpenNativeUI.core.backends.hermesgateway.HermesGatewayOAuthSession
import com.morphdev.OpenNativeUI.core.backends.hermesgateway.HermesGatewayOAuthStore
import com.morphdev.OpenNativeUI.core.backends.hermesgateway.HermesGatewayOAuthTokens
import com.morphdev.OpenNativeUI.core.connections.InMemorySecretStore
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

class HermesGatewayOAuthContractTest {
    private lateinit var server: MockWebServer

    @Before
    fun setUp() {
        server = MockWebServer()
        server.start()
    }

    @After
    fun tearDown() {
        runCatching { server.shutdown() }
    }

    private fun metadata() = HermesGatewayOAuthMetadata(
        issuer = server.url("/").toString().trimEnd('/'),
        authorizationEndpoint = server.url("/authorize").toString(),
        tokenEndpoint = server.url("/token").toString(),
    )

    @Test
    fun discoveryAndIssuerValidation() = runBlocking {
        val issuer = server.url("/").toString().trimEnd('/')
        server.enqueue(
            MockResponse().setBody(
                """{"issuer":"$issuer","authorization_endpoint":"${server.url("/authorize")}","token_endpoint":"${server.url("/token")}"}""",
            ),
        )
        val client = HermesGatewayOAuthClient()
        val discovered = client.discover(server.url("/").toString())
        assertEquals(issuer, discovered.issuer)
        assertEquals(server.url("/authorize").toString(), discovered.authorizationEndpoint)

        server.enqueue(
            MockResponse().setBody(
                """{"issuer":"http://evil.test","authorization_endpoint":"http://evil.test/a","token_endpoint":"http://evil.test/t"}""",
            ),
        )
        try {
            client.discover(server.url("/").toString())
            fail("Expected issuer mismatch")
        } catch (error: HermesGatewayOAuthException) {
            assertTrue(error.message!!.contains("issuer"))
        }
    }

    @Test
    fun authorizationUrlCarriesS256AndState() {
        val client = HermesGatewayOAuthClient()
        val verifier = "verifier-123"
        val url = client.authorizationUrl(
            metadata = metadata(),
            clientId = "client-1",
            redirectUri = "opennativeui://gateway-auth",
            state = "state-1",
            codeVerifier = verifier,
            scopes = listOf("gateway.read", "gateway.write"),
        )
        assertTrue(url.contains("response_type=code"))
        assertTrue(url.contains("client_id=client-1"))
        assertTrue(url.contains("state=state-1"))
        assertTrue(url.contains("code_challenge_method=S256"))
        assertTrue(url.contains("code_challenge=${HermesGatewayOAuthClient.codeChallenge(verifier)}"))
        assertTrue(url.contains("scope=gateway.read%20gateway.write"))
    }

    @Test
    fun exchangeStateMismatchDoesNotPost() = runBlocking {
        val client = HermesGatewayOAuthClient()
        try {
            client.exchange(
                metadata = metadata(),
                clientId = "client-1",
                redirectUri = "opennativeui://gateway-auth",
                code = "code-1",
                codeVerifier = "verifier",
                state = "wrong",
                expectedState = "state-1",
            )
            fail("Expected state mismatch")
        } catch (error: HermesGatewayOAuthException) {
            assertTrue(error.message!!.contains("state"))
        }
        assertEquals(0, server.requestCount)
    }

    @Test
    fun exchangeParsesTokensAndRefreshPreservesRefreshToken() = runBlocking {
        server.enqueue(
            MockResponse().setBody(
                """{"access_token":"at","refresh_token":"rt","expires_in":3600,"token_type":"Bearer"}""",
            ),
        )
        val client = HermesGatewayOAuthClient()
        val tokens = client.exchange(
            metadata = metadata(),
            clientId = "client-1",
            redirectUri = "opennativeui://gateway-auth",
            code = "code-1",
            codeVerifier = "verifier",
            state = "state-1",
            expectedState = "state-1",
            nowMs = 1_000,
        )
        assertEquals("at", tokens.accessToken)
        assertEquals("rt", tokens.refreshToken)
        assertEquals(3_601_000L, tokens.expiresAtMs)
        val body = server.takeRequest().body.readUtf8()
        assertTrue(body.contains("grant_type=authorization_code"))
        assertTrue(body.contains("code=code-1"))
        assertTrue(body.contains("code_verifier=verifier"))

        server.enqueue(MockResponse().setBody("""{"access_token":"new","expires_in":60}"""))
        val refreshed = client.refresh(
            metadata = metadata(),
            clientId = "client-1",
            refreshToken = "rt-old",
            nowMs = 5_000,
        )
        assertEquals("new", refreshed.accessToken)
        assertEquals("rt-old", refreshed.refreshToken)
        assertEquals(65_000L, refreshed.expiresAtMs)
        assertTrue(HermesGatewayOAuthClient.isExpired(refreshed, nowMs = 10_000))
        assertFalse(HermesGatewayOAuthClient.isExpired(refreshed, nowMs = 1_000))
    }

    @Test
    fun sessionStartCompleteAndRefresh() = runBlocking {
        val issuer = server.url("/").toString().trimEnd('/')
        server.dispatcher = object : okhttp3.mockwebserver.Dispatcher() {
            override fun dispatch(
                request: okhttp3.mockwebserver.RecordedRequest,
            ): MockResponse = when {
                request.path?.startsWith("/.well-known") == true -> MockResponse().setBody(
                    """{"issuer":"$issuer","authorization_endpoint":"${server.url("/authorize")}","token_endpoint":"${server.url("/token")}"}""",
                )
                request.path == "/token" -> {
                    val body = request.body.readUtf8()
                    if (body.contains("grant_type=refresh_token")) {
                        MockResponse().setBody("""{"access_token":"fresh","expires_in":3600}""")
                    } else {
                        MockResponse().setBody(
                            """{"access_token":"at","refresh_token":"rt","expires_in":3600}""",
                        )
                    }
                }
                else -> MockResponse().setResponseCode(404)
            }
        }
        val secretStore = InMemorySecretStore()
        val oauthStore = HermesGatewayOAuthStore(secretStore)
        val session = HermesGatewayOAuthSession(
            baseUrl = server.url("/").toString(),
            redirectUri = "opennativeui://gateway-auth",
            clientId = "client-1",
            connectionId = "conn-1",
            store = oauthStore,
            now = { 1_000 },
        )
        val url = session.start()
        val state = url.substringAfter("state=").substringBefore("&")
        val callback = "opennativeui://gateway-auth?code=code-1&state=$state"
        val grant = session.complete(callback)
        assertEquals("at", grant.tokens.accessToken)
        assertEquals(server.url("/token").toString(), grant.tokenEndpoint)
        assertEquals(grant, oauthStore.load("conn-1"))
        assertEquals("at", session.validAccessToken())

        oauthStore.save(
            "conn-1",
            grant.copy(
                tokens = HermesGatewayOAuthTokens(
                    accessToken = "old",
                    refreshToken = "rt",
                    expiresAtMs = 1_000,
                ),
            ),
        )
        assertEquals("fresh", session.validAccessToken())
        assertEquals("rt", oauthStore.load("conn-1")?.tokens?.refreshToken)
    }

    @Test
    fun grantStoreRoundTrip() {
        val store = HermesGatewayOAuthStore(InMemorySecretStore())
        val grant = HermesGatewayOAuthGrant(
            issuer = "https://gateway.test",
            clientId = "client-1",
            redirectUri = "opennativeui://gateway-auth",
            tokens = HermesGatewayOAuthTokens(accessToken = "at", refreshToken = "rt"),
        )
        store.save("conn-1", grant)
        assertEquals(grant, store.load("conn-1"))
        store.delete("conn-1")
        assertNull(store.load("conn-1"))
    }
}
