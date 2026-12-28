package com.morphdev.nui.voice

import android.content.Context
import com.morphdev.nui.core.voice.StandardVoiceAdapter
import com.morphdev.nui.core.voice.StandardVoicePreferences

class VoicePreferencesStore(context: Context) {
    private val prefs = context.applicationContext
        .getSharedPreferences("nui_voice", Context.MODE_PRIVATE)

    fun load(): StandardVoicePreferences {
        val adapter = prefs.getString(KEY_ADAPTER, null)
            ?.let { runCatching { StandardVoiceAdapter.valueOf(it) }.getOrNull() }
            ?: StandardVoiceAdapter.AUTO
        return StandardVoicePreferences(
            adapter = adapter,
            silenceHoldMilliseconds = prefs.getInt(KEY_SILENCE, 1_200),
            thresholdDBFS = prefs.getFloat(KEY_THRESHOLD, -45f).toDouble(),
            serverVoiceID = prefs.getString(KEY_SERVER_VOICE, null),
            speed = prefs.getFloat(KEY_SPEED, 1f).toDouble(),
            language = prefs.getString(KEY_LANGUAGE, null),
            serverTTSEnabled = prefs.getBoolean(KEY_SERVER_TTS, false),
            autoSpeakDictationReplies = prefs.getBoolean(KEY_AUTO_SPEAK, false),
        ).normalized()
    }

    fun save(preferences: StandardVoicePreferences) {
        val value = preferences.normalized()
        prefs.edit()
            .putString(KEY_ADAPTER, value.adapter.name)
            .putInt(KEY_SILENCE, value.silenceHoldMilliseconds)
            .putFloat(KEY_THRESHOLD, value.thresholdDBFS.toFloat())
            .putString(KEY_SERVER_VOICE, value.serverVoiceID)
            .putFloat(KEY_SPEED, value.speed.toFloat())
            .putString(KEY_LANGUAGE, value.language)
            .putBoolean(KEY_SERVER_TTS, value.serverTTSEnabled)
            .putBoolean(KEY_AUTO_SPEAK, value.autoSpeakDictationReplies)
            .apply()
    }

    private companion object {
        const val KEY_ADAPTER = "adapter"
        const val KEY_SILENCE = "silence"
        const val KEY_THRESHOLD = "threshold"
        const val KEY_SERVER_VOICE = "server_voice"
        const val KEY_SPEED = "speed"
        const val KEY_LANGUAGE = "language"
        const val KEY_SERVER_TTS = "server_tts"
        const val KEY_AUTO_SPEAK = "auto_speak_dictation"
    }
}
