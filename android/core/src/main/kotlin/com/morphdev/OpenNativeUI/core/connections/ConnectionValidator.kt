package com.morphdev.OpenNativeUI.core.connections

import com.morphdev.OpenNativeUI.core.NuiError
import java.net.URI

object ConnectionValidator {
    private val reservedHeaders = setOf("host", "content-length", "connection", "upgrade")
    private val validHeaderName = Regex("^[!#$%&'*+.^_`|~0-9A-Za-z-]+$")

    fun normalizedBaseUrl(input: String): String {
        val trimmed = input.trim()
        if (trimmed.isEmpty()) {
            throw NuiError.InvalidConfiguration("Enter an HTTP or HTTPS server URL.")
        }
        if (trimmed.length > 2_048) {
            throw NuiError.InvalidConfiguration("The server URL is too long.")
        }
        if (trimmed.any { it == '\r' || it == '\n' || it == '\u0000' }) {
            throw NuiError.InvalidConfiguration("The server URL contains invalid characters.")
        }
        val uri = try {
            URI(trimmed)
        } catch (_: Exception) {
            throw NuiError.InvalidConfiguration("The server URL is invalid.")
        }
        val scheme = uri.scheme?.lowercase()
        if (scheme != "http" && scheme != "https") {
            throw NuiError.InvalidConfiguration("Enter an HTTP or HTTPS server URL.")
        }
        if (uri.host.isNullOrEmpty()) {
            throw NuiError.InvalidConfiguration("The server URL is missing a host.")
        }
        if (uri.userInfo != null || uri.query != null || uri.fragment != null) {
            throw NuiError.InvalidConfiguration(
                "Enter a server URL without credentials, a query, or a fragment.",
            )
        }
        val path = uri.rawPath.orEmpty().trimEnd('/')
        return buildString {
            append(scheme)
            append("://")
            append(uri.host)
            if (uri.port != -1) {
                append(':')
                append(uri.port)
            }
            append(path)
        }
    }

    fun validateHeaders(headers: Map<String, String>) {
        val seen = mutableSetOf<String>()
        var totalBytes = 0
        for ((name, value) in headers) {
            if (!validHeaderName.matches(name)) {
                throw NuiError.InvalidConfiguration("Custom headers must have valid names.")
            }
            val lower = name.lowercase()
            if (!seen.add(lower)) {
                throw NuiError.InvalidConfiguration("Custom header names must be unique.")
            }
            if (lower in reservedHeaders || lower.startsWith("sec-websocket-")) {
                throw NuiError.InvalidConfiguration("$name is a reserved header.")
            }
            if (value.any { it == '\r' || it == '\n' || it == '\u0000' }) {
                throw NuiError.InvalidConfiguration(
                    "Custom header values must be single-line.",
                )
            }
            if (value.length > 16_384) {
                throw NuiError.InvalidConfiguration("Custom header values are too long.")
            }
            totalBytes += name.length + value.length
        }
        if (totalBytes > 65_536) {
            throw NuiError.InvalidConfiguration("Custom headers are too large.")
        }
    }

    fun validate(profile: ConnectionProfile) {
        if (profile.name.isBlank()) {
            throw NuiError.InvalidConfiguration("Give this connection a name.")
        }
        normalizedBaseUrl(profile.baseUrl)
        validateHeaders(profile.headers)
    }
}
