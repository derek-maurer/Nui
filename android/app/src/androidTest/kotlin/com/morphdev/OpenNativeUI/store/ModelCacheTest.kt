package com.morphdev.OpenNativeUI.store

import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatModel
import com.morphdev.OpenNativeUI.core.connections.AccountScope
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ModelCacheTest {
    private lateinit var database: NuiDatabase
    private lateinit var cache: ModelCache
    private val scope = AccountScope("c", "a")

    @Before
    fun setUp() {
        database = Room.inMemoryDatabaseBuilder(
            InstrumentationRegistry.getInstrumentation().targetContext,
            NuiDatabase::class.java,
        ).allowMainThreadQueries().build()
        val dao = database.dao()
        cache = ModelCache(NuiStoreRepository(dao))
        runBlocking {
            dao.insertAccount(
                AccountScopeEntity(
                    recordKey = "c|a",
                    connectionId = "c",
                    accountId = "a",
                    backendKind = "openai",
                    label = "Direct",
                    needsReauth = false,
                    origin = "native",
                ),
            )
        }
    }

    @After
    fun tearDown() {
        database.close()
    }

    @Test
    fun savesAndReloadsModels() = runBlocking {
        val models = listOf(
            ChatModel(id = "m1", name = "Model One", ownedBy = "vendor"),
            ChatModel(id = "m2", name = "Model Two", ownedBy = "vendor"),
        )
        cache.save(scope, models)
        assertEquals(models, cache.load(scope))
    }

    @Test
    fun fallsBackToCacheWhenDiscoveryFails() = runBlocking {
        val cached = listOf(ChatModel(id = "m1", name = "Cached", ownedBy = "vendor"))
        cache.save(scope, cached)
        val loaded = cache.loadOrFallback(scope) {
            throw IllegalStateException("offline")
        }
        assertEquals(cached, loaded)
    }

    @Test
    fun rethrowsWhenDiscoveryFailsAndCacheIsEmpty() = runBlocking {
        try {
            cache.loadOrFallback(scope) { throw IllegalStateException("offline") }
            throw AssertionError("Expected discovery failure")
        } catch (error: IllegalStateException) {
            assertTrue(error.message!!.contains("offline"))
        }
    }

    @Test
    fun discoverySuccessDoesNotUseCache() = runBlocking {
        cache.save(scope, listOf(ChatModel(id = "old", name = "Old", ownedBy = "v")))
        val fresh = listOf(ChatModel(id = "new", name = "New", ownedBy = "v"))
        assertEquals(fresh, cache.loadOrFallback(scope) { fresh })
    }
}
