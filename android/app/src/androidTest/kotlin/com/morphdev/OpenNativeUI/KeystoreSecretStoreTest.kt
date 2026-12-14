package com.morphdev.OpenNativeUI

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class KeystoreSecretStoreTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    @Test
    fun encryptsDecryptsAndDeletesSecrets() {
        val store = KeystoreSecretStore(context)
        val key = "test-${System.nanoTime()}"
        val payload = """{"token":"super-secret"}""".toByteArray()

        store.write(key, payload)
        assertArrayEquals(payload, store.read(key))

        store.delete(key)
        assertNull(store.read(key))
    }

    @Test
    fun separateKeysAreIsolated() {
        val store = KeystoreSecretStore(context)
        val keyA = "a-${System.nanoTime()}"
        val keyB = "b-${System.nanoTime()}"
        store.write(keyA, "one".toByteArray())
        store.write(keyB, "two".toByteArray())
        assertEquals("one", String(store.read(keyA) ?: ByteArray(0)))
        assertEquals("two", String(store.read(keyB) ?: ByteArray(0)))
    }
}
