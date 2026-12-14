package com.morphdev.OpenNativeUI.store

import android.content.Context
import com.morphdev.OpenNativeUI.core.connections.AccountScope

/** Persists gateway session routes and pending metadata per account. */
class GatewayMetadataStore(context: Context) {
    private val prefs = context.applicationContext
        .getSharedPreferences("nui_gateway_metadata", Context.MODE_PRIVATE)

    fun load(scope: AccountScope): String? = prefs.getString(key(scope), null)

    fun save(scope: AccountScope, text: String) {
        prefs.edit().putString(key(scope), text).apply()
    }

    private fun key(scope: AccountScope) =
        "${scope.connectionId}.${scope.accountId}"
}
