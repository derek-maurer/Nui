package com.morphdev.nui

import android.content.Context
import android.media.AudioAttributes
import android.media.SoundPool

/** Short cues around a voice conversation, without requesting audio focus. */
interface VoiceCuePlayer {
    val startCueMillis: Long
    val endCueMillis: Long
    fun playConversationStart()
    fun playConversationEnd()
}

/**
 * Plays the bundled chime cues through SoundPool.
 *
 * `USAGE_ASSISTANCE_SONIFICATION` is the platform's UI-feedback route: it mixes
 * with whatever is already playing and never requests audio focus, so a short
 * cue cannot pause music or a video. Conversation cues use `USAGE_MEDIA` with
 * speech content so they share the assistant's media output route while still
 * never requesting focus or changing the microphone's audio mode.
 */
class ChimePlayer(context: Context) : VoiceCuePlayer {
    private val preferences = context.getSharedPreferences("nui", 0)

    private val soundPool = SoundPool.Builder()
        .setMaxStreams(1)
        .setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build(),
        )
        .build()

    private val cuePool = SoundPool.Builder()
        .setMaxStreams(1)
        .setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build(),
        )
        .build()

    private val soundId = soundPool.load(context, R.raw.response_chime, 1)
    private val cueSoundIds: Map<ConversationCue, Int> =
        ConversationCue.entries.associateWith { cue ->
            cuePool.load(context, cueResource(cue), 1)
        }
    private val loadedCueIds = mutableSetOf<Int>()
    private val pendingCues = mutableListOf<ConversationCue>()
    private var loaded = false
    private var pending = false

    override val startCueMillis: Long
        get() = if (voiceModeChimeEnabled()) CUE_MILLIS else 0L
    override val endCueMillis: Long = CUE_MILLIS

    init {
        soundPool.setOnLoadCompleteListener { _, sampleId, status ->
            if (sampleId != soundId || status != 0) return@setOnLoadCompleteListener
            loaded = true
            if (pending) {
                pending = false
                playLoaded()
            }
        }
        cuePool.setOnLoadCompleteListener { _, sampleId, status ->
            if (status != 0) return@setOnLoadCompleteListener
            loadedCueIds.add(sampleId)
            val iterator = pendingCues.iterator()
            while (iterator.hasNext()) {
                val cue = iterator.next()
                if (cueSoundIds[cue] != sampleId) continue
                iterator.remove()
                if (voiceModeChimeEnabled()) {
                    playLoadedCue(cue)
                }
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

    override fun playConversationStart() {
        playCue(ConversationCue.Start)
    }

    override fun playConversationEnd() {
        playCue(ConversationCue.End)
    }

    private fun playCue(cue: ConversationCue) {
        if (!voiceModeChimeEnabled()) {
            pendingCues.clear()
            return
        }
        val sound = cueSoundIds[cue] ?: return
        if (sound in loadedCueIds) {
            playLoadedCue(cue)
        } else if (cue !in pendingCues) {
            pendingCues.add(cue)
        }
    }

    private fun voiceModeChimeEnabled(): Boolean =
        preferences.getBoolean("nui.voiceModeChime", true)

    private fun playLoaded() {
        soundPool.play(soundId, VOLUME, VOLUME, 1, 0, 1f)
    }

    private fun playLoadedCue(cue: ConversationCue) {
        val sound = cueSoundIds[cue] ?: return
        cuePool.play(sound, CUE_VOLUME, CUE_VOLUME, 1, 0, 1f)
    }

    private fun cueResource(cue: ConversationCue): Int =
        when (cue) {
            ConversationCue.Start -> R.raw.voice_chime_start
            ConversationCue.End -> R.raw.voice_chime_end
        }

    private enum class ConversationCue {
        Start,
        End,
    }

    private companion object {
        const val VOLUME = 0.5f
        const val CUE_VOLUME = 0.85f
        const val CUE_MILLIS = 1200L
    }
}
