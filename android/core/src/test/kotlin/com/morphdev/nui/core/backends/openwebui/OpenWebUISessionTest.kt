package com.morphdev.nui.core.backends.openwebui

import com.morphdev.nui.core.NuiError
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.atomic.AtomicReference

class OpenWebUISessionTest {
    @Test
    fun expiredAccessTokenRefreshesBeforeRequest() = runBlocking {
        val paths = mutableListOf<String>()
        val refreshed = AtomicReference<OpenWebUISessionCredentials?>()
        val future = System.currentTimeMillis() / 1_000 + 900
        val http = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val path = request.url.encodedPath
            paths += path
            when (path) {
                "/api/v1/auths/sessions/refresh" -> {
                    val body = request.body!!.let { body ->
                        val buffer = okio.Buffer()
                        body.writeTo(buffer)
                        buffer.readUtf8()
                    }
                    assertTrue(body.contains("\"refresh_token\":\"refresh-1\""))
                    jsonResponse(
                        request,
                        """{"session_id":"session-1","token":"token-2","expires_at":$future,"refresh_token":"refresh-2"}""",
                    )
                }
                "/api/v1/chats/" -> {
                    assertEquals("Bearer token-2", request.header("Authorization"))
                    jsonResponse(request, "[]")
                }
                else -> error("Unexpected path $path")
            }
        }.build()
        val client = OpenWebUIClient(
            baseUrl = "https://example.test",
            token = "token-1",
            httpClient = http,
            refreshToken = "refresh-1",
            expiresAt = System.currentTimeMillis() / 1_000 - 60,
            onSessionRefreshed = { refreshed.set(it) },
        )

        assertTrue(client.listConversations(1).isEmpty())
        assertEquals(listOf("/api/v1/auths/sessions/refresh", "/api/v1/chats/"), paths)
        assertEquals("token-2", refreshed.get()?.token)
        assertEquals("refresh-2", refreshed.get()?.refreshToken)
        assertEquals("session-1", refreshed.get()?.sessionId)
        assertEquals("token-2", client.token)
    }

    @Test
    fun unauthorizedRequestRefreshesAndRetriesOnce() = runBlocking {
        val paths = mutableListOf<String>()
        val future = System.currentTimeMillis() / 1_000 + 900
        val http = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val path = request.url.encodedPath
            paths += path
            when (path) {
                "/api/v1/auths/" -> {
                    if (request.header("Authorization") == "Bearer token-1") {
                        jsonResponse(request, """{"detail":"Invalid token"}""", code = 401)
                    } else {
                        assertEquals("Bearer token-2", request.header("Authorization"))
                        jsonResponse(
                            request,
                            """{"id":"user-1","email":"user@example.test","name":"Alex","role":"user"}""",
                        )
                    }
                }
                "/api/v1/auths/sessions/refresh" -> jsonResponse(
                    request,
                    """{"session_id":"session-1","token":"token-2","expires_at":$future,"refresh_token":"refresh-2"}""",
                )
                else -> error("Unexpected path $path")
            }
        }.build()
        val client = OpenWebUIClient(
            baseUrl = "https://example.test",
            token = "token-1",
            httpClient = http,
            refreshToken = "refresh-1",
            expiresAt = future,
        )

        val user = client.validateSession()

        assertEquals("user-1", user.id)
        assertEquals(
            listOf("/api/v1/auths/", "/api/v1/auths/sessions/refresh", "/api/v1/auths/"),
            paths,
        )
    }

    @Test
    fun refreshRetriesReuseRequestIdAfterTransientFailure() = runBlocking {
        val requestIds = mutableListOf<String>()
        val attempts = java.util.concurrent.atomic.AtomicInteger()
        val future = System.currentTimeMillis() / 1_000 + 900
        val http = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val path = request.url.encodedPath
            when (path) {
                "/api/v1/auths/sessions/refresh" -> {
                    val body = request.body!!.let { body ->
                        val buffer = okio.Buffer()
                        body.writeTo(buffer)
                        buffer.readUtf8()
                    }
                    val root = kotlinx.serialization.json.Json.parseToJsonElement(body)
                        .let { it as kotlinx.serialization.json.JsonObject }
                    synchronized(requestIds) {
                        requestIds += root["request_id"]!!.jsonPrimitive.content
                    }
                    if (attempts.incrementAndGet() == 1) {
                        jsonResponse(
                            request,
                            """{"detail":"Unavailable"}""",
                            code = 503,
                        )
                    } else {
                        jsonResponse(
                            request,
                            """{"session_id":"session-1","token":"token-2","expires_at":$future,"refresh_token":"refresh-2"}""",
                        )
                    }
                }
                "/api/v1/chats/" -> {
                    assertEquals("Bearer token-2", request.header("Authorization"))
                    jsonResponse(request, "[]")
                }
                else -> error("Unexpected path $path")
            }
        }.build()
        val client = OpenWebUIClient(
            baseUrl = "https://example.test",
            token = "token-1",
            httpClient = http,
            refreshToken = "refresh-1",
            expiresAt = System.currentTimeMillis() / 1_000 - 60,
        )

        val failure = runCatching { client.listConversations(1) }.exceptionOrNull()
        assertTrue(failure is NuiError.Remote)
        assertEquals(503, (failure as NuiError.Remote).code)

        val restarted = OpenWebUIClient(
            baseUrl = "https://example.test",
            token = "token-1",
            httpClient = http,
            refreshToken = "refresh-1",
            expiresAt = System.currentTimeMillis() / 1_000 - 60,
        )
        assertTrue(restarted.listConversations(1).isEmpty())
        assertEquals(2, requestIds.size)
        assertEquals(requestIds[0], requestIds[1])
    }

    @Test
    fun nativeSessionUpgradeEligibilityRequiresSessionJwt() {
        fun jwt(payload: String): String {
            val encoded = java.util.Base64.getUrlEncoder().withoutPadding()
                .encodeToString(payload.toByteArray(Charsets.UTF_8))
            return "e30.$encoded.sig"
        }
        assertTrue(
            isUpgradeableOpenWebUISessionToken(
                jwt("""{"id":"user-1","sid":"session-1","typ":"session"}"""),
            ),
        )
        assertTrue(!isUpgradeableOpenWebUISessionToken("sk-api-key"))
        assertTrue(!isUpgradeableOpenWebUISessionToken(jwt("""{"id":"user-1"}""")))
        assertTrue(!isUpgradeableOpenWebUISessionToken("opaque-token"))
    }

    @Test
    fun transientRefreshFailureIsNotAuthenticationRejection() = runBlocking {
        val future = System.currentTimeMillis() / 1_000 + 900
        val http = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            when (request.url.encodedPath) {
                "/api/v1/auths/" -> jsonResponse(
                    request,
                    """{"detail":"Invalid token"}""",
                    code = 401,
                )
                "/api/v1/auths/sessions/refresh" -> jsonResponse(
                    request,
                    """{"detail":"Unavailable"}""",
                    code = 503,
                )
                else -> error("Unexpected path ${request.url.encodedPath}")
            }
        }.build()
        val client = OpenWebUIClient(
            baseUrl = "https://example.test",
            token = "token-1",
            httpClient = http,
            refreshToken = "refresh-1",
            expiresAt = future,
        )

        val failure = runCatching { client.validateSession() }.exceptionOrNull()
        assertTrue(failure is NuiError.Remote)
        assertEquals(503, (failure as NuiError.Remote).code)
    }

    @Test
    fun createNativeSessionExchangesBootstrapToken() = runBlocking {
        val future = System.currentTimeMillis() / 1_000 + 900
        val http = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            assertEquals("/api/v1/auths/sessions", request.url.encodedPath)
            assertEquals("Bearer bootstrap", request.header("Authorization"))
            val body = request.body!!.let { body ->
                val buffer = okio.Buffer()
                body.writeTo(buffer)
                buffer.readUtf8()
            }
            assertTrue(body.contains("\"name\":\"Nui on Android\""))
            jsonResponse(
                request,
                """{"session_id":"session-1","token":"token-2","expires_at":$future,"refresh_token":"refresh-2"}""",
            )
        }.build()
        val client = OpenWebUIClient(
            baseUrl = "https://example.test",
            token = "bootstrap",
            httpClient = http,
        )

        val session = client.createNativeSession("Nui on Android")

        assertEquals("token-2", session.token)
        assertEquals("refresh-2", session.refreshToken)
        assertEquals("session-1", session.sessionId)
        assertEquals(future, session.expiresAt)
        assertEquals("token-2", client.token)
    }

    private fun jsonResponse(request: Request, json: String, code: Int = 200): Response =
        Response.Builder()
            .request(request)
            .protocol(Protocol.HTTP_1_1)
            .code(code)
            .message(if (code == 200) "OK" else "Error")
            .body(json.toResponseBody("application/json".toMediaType()))
            .build()
}
