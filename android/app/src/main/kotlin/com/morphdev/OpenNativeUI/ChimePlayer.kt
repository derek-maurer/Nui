package com.morphdev.OpenNativeUI

import android.content.Context
import android.media.AudioAttributes
import android.media.SoundPool

/**
 * Plays the one bundled response-complete chime through SoundPool.
 *
 * USAGE_ASSISTANCE_SONIFICATION is the platform's UI-feedback route: it mixes
 * with whatever is already playing and never requests audio focus, so a short
 * cue cannot pause music or a video.
 */
class ChimePlayer(context: Context) {
    private val soundPool = SoundPool.Builder()
        .setMaxStreams(1)
        .setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build(),
        )
        .build()

    private val soundId = soundPool.load(context, R.raw.response_chime, 1)
    private var loaded = false
    private var pending = false

    init {
        soundPool.setOnLoadCompleteListener { _, sampleId, status ->
            if (sampleId != soundId || status != 0) return@setOnLoadCompleteListener
            loaded = true
            if (pending) {
                pending = false
                playLoaded()
            }
        }
    }

    fun play() {
        if (loaded) {
            playLoaded()
        } else {
            // The first completion can race the asynchronous decode.
            pending = true
        }
    }

    private fun playLoaded() {
        soundPool.play(soundId, VOLUME, VOLUME, 1, 0, 1f)
    }

    private companion object {
        const val VOLUME = 0.5f
    }
}
