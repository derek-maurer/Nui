package com.morphdev.OpenNativeUI

import android.content.Context
import androidx.room.Room
import com.morphdev.OpenNativeUI.core.backends.ChatBackend
import com.morphdev.OpenNativeUI.core.backends.direct.DirectProviderKind
import com.morphdev.OpenNativeUI.core.backends.direct.OllamaClient
import com.morphdev.OpenNativeUI.core.backends.direct.OpenAICompatibleClient
import com.morphdev.OpenNativeUI.core.backends.hermes.HermesChatBackend
import com.morphdev.OpenNativeUI.core.backends.hermes.HermesClient
import com.morphdev.OpenNativeUI.core.backends.hermesgateway.HermesGatewayChatBackend
import com.morphdev.OpenNativeUI.core.backends.hermesgateway.HermesGatewayClient
import com.morphdev.OpenNativeUI.core.backends.openwebui.OpenWebUIClient
import com.morphdev.OpenNativeUI.core.connections.BackendKind
import com.morphdev.OpenNativeUI.core.connections.ConnectionProfile
import com.morphdev.OpenNativeUI.core.connections.CredentialVault
import com.morphdev.OpenNativeUI.store.NuiDatabase
import com.morphdev.OpenNativeUI.store.NuiStoreRepository
import com.morphdev.OpenNativeUI.core.backends.hermesgateway.HermesGatewayOAuthStore

class AppContainer(context: Context) {
    val appContext: Context = context.applicationContext
    val vault = CredentialVault(KeystoreSecretStore(context.applicationContext))
    val database: NuiDatabase by lazy {
        Room.databaseBuilder(
            context.applicationContext,
            NuiDatabase::class.java,
            "nui.db",
        ).build()
    }
    val store: NuiStoreRepository by lazy { NuiStoreRepository(database.dao()) }
    val gatewayOAuthStore: HermesGatewayOAuthStore by lazy {
        HermesGatewayOAuthStore(KeystoreSecretStore(context.applicationContext))
    }

    fun backend(profile: ConnectionProfile, token: String?): ChatBackend =
        when (profile.kind) {
            BackendKind.OPEN_WEB_UI -> OpenWebUIClient(
                baseUrl = profile.baseUrl,
                token = token,
                headers = profile.headers,
            )
            BackendKind.OPEN_AI -> OpenAICompatibleClient(
                baseUrl = profile.baseUrl,
                kind = DirectProviderKind.OPEN_AI,
                token = token,
                authMode = profile.authMode,
                apiVersion = profile.apiVersion,
                headers = profile.headers,
            )
            BackendKind.OPEN_ROUTER -> OpenAICompatibleClient(
                baseUrl = profile.baseUrl,
                kind = DirectProviderKind.OPEN_ROUTER,
                token = token,
                authMode = "bearer",
                headers = profile.headers,
            )
            BackendKind.OLLAMA -> OllamaClient(
                baseUrl = profile.baseUrl,
                token = token,
                headers = profile.headers,
            )
            BackendKind.HERMES -> HermesChatBackend(
                HermesClient(
                    baseUrl = profile.baseUrl,
                    token = token,
                    headers = profile.headers,
                ),
            )
            BackendKind.HERMES_DESKTOP -> HermesGatewayChatBackend(
                HermesGatewayClient(
                    baseUrl = profile.baseUrl,
                    token = token,
                    headers = profile.headers,
                ),
            )
        }

    fun client(profile: ConnectionProfile, token: String?): OpenWebUIClient =
        OpenWebUIClient(
            baseUrl = profile.baseUrl,
            token = token,
            headers = profile.headers,
        )
}
