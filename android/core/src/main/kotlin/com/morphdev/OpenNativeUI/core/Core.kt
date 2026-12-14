package com.morphdev.OpenNativeUI.core

import kotlinx.serialization.json.Json

val NuiJson: Json = Json {
    ignoreUnknownKeys = true
    encodeDefaults = true
    explicitNulls = false
}

sealed class NuiError(message: String, val code: Int? = null) : Exception(message) {
    class InvalidConfiguration(message: String) : NuiError(message)
    class Unauthenticated(message: String) : NuiError(message, 401)
    class PermissionDenied(message: String) : NuiError(message, 403)
    class Network(message: String) : NuiError(message)
    class Timeout(message: String) : NuiError(message)
    class Remote(message: String, code: Int?) : NuiError(message, code)
    class Decoding(message: String) : NuiError(message)
    class Interrupted(message: String) : NuiError(message)
    data object Cancelled : NuiError("The request was cancelled.")
}
