package com.morphdev.nui.core.backends.openwebui

import kotlinx.coroutines.runBlocking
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
