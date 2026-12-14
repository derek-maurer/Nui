package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.connections.AccountScope
import com.morphdev.OpenNativeUI.core.connections.CredentialVault
import com.morphdev.OpenNativeUI.core.connections.InMemorySecretStore
import com.morphdev.OpenNativeUI.core.migration.LegacyRegistryCredentialImporter
import com.morphdev.OpenNativeUI.core.migration.LegacySecureItem
import com.morphdev.OpenNativeUI.core.migration.SecretStoreLegacySource
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class LegacyCredentialImportContractTest {
    private val payload = """
    {
      "connections": [
        {
          "id": "conn-1",
          "name": "Legacy Direct",
          "kind": "openai",
          "base_url": "https://legacy.test",
          "headers": {},
          "options": {}
        }
      ],
      "accounts": [
        {
          "connectionId": "conn-1",
          "accountId": "acct-1",
          "label": "Legacy user",
          "credentials": {"token": "legacy-token"},
          "user": {"id": "user-1", "email": "legacy@test", "name": "Legacy", "role": "user"}
        },
        {
          "connectionId": "conn-1",
          "accountId": "acct-2",
          "label": "Needs reauth",
          "credentials": {}
        }
      ]
    }
    """.trimIndent()

    @Test
    fun importsRegistryAndCredentialsIdempotently() {
        val store = InMemorySecretStore()
        store.write("legacy-registry", payload.toByteArray())
        val vault = CredentialVault(store)
        val items = SecretStoreLegacySource(
            store,
            listOf("legacy-registry", "missing"),
        ).items()
        assertEquals(1, items.size)
        assertEquals(payload.toByteArray().toList(), items.first().data.toList())

        val importer = LegacyRegistryCredentialImporter(vault)
        val report = importer.import(items)
        assertEquals(1, report.connectionsImported)
        assertEquals(2, report.accountsImported)
        assertEquals(1, report.credentialsImported)
        assertEquals(1, report.needsReauth)

        val registry = vault.loadRegistry()
        assertEquals(1, registry.connections.size)
        assertEquals(2, registry.accounts.size)
        assertEquals(
            "legacy-token",
            vault.loadCredentials(AccountScope("conn-1", "acct-1"))?.token,
        )

        val second = importer.import(items)
        assertEquals(0, second.connectionsImported)
        assertEquals(0, second.accountsImported)
        assertEquals(0, second.credentialsImported)
        assertTrue(second.skipped > 0)
    }

    @Test
    fun unknownPayloadItemsAreSkipped() {
        val store = InMemorySecretStore()
        store.write("junk", "not json".toByteArray())
        val report = LegacyRegistryCredentialImporter(CredentialVault(store)).import(
            listOf(LegacySecureItem("junk", "not json".toByteArray())),
        )
        assertEquals(0, report.connectionsImported)
        assertEquals(0, report.accountsImported)
        assertEquals(1, report.skipped)
    }
}
