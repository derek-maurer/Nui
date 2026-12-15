package com.morphdev.nui

import android.content.Context
import android.media.AudioAttributes
import android.media.SoundPool
import android.os.Handler
import android.os.Looper

enum class VoiceChimeStyle(
    val rawValue: String,
    val label: String,
    val startCueMillis: Long,
) {
    GLASS("glass", "Glass", 300L),
    WARM("warm", "Warm", 320L),
    MALLET("mallet", "Mallet", 280L),
    CLASSIC("classic", "Original", 260L);

    companion object {
        fun from(raw: String?): VoiceChimeStyle =
            entries.firstOrNull { it.rawValue == raw } ?: GLASS
    }
}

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
    private val handler = Handler(Looper.getMainLooper())

    private data class CueKey(val style: VoiceChimeStyle, val cue: ConversationCue)
    private data class PendingCue(val key: CueKey, val ignoreSetting: Boolean)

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
    private val cueSoundIds: Map<CueKey, Int> = buildMap {
        for (style in VoiceChimeStyle.entries) {
            for (cue in ConversationCue.entries) {
                put(CueKey(style, cue), cuePool.load(context, cueResource(style, cue), 1))
            }
        }
    }
    private val loadedCueIds = mutableSetOf<Int>()
    private val pendingCues = mutableListOf<PendingCue>()
    private var previewRunnable: Runnable? = null
    private var loaded = false
    private var pending = false

    override val startCueMillis: Long
        get() = if (voiceModeChimeEnabled()) selectedStyle.startCueMillis else 0L
    override val endCueMillis: Long = 300L

    private val selectedStyle: VoiceChimeStyle
        get() = VoiceChimeStyle.from(preferences.getString("nui.voiceChimeStyle", null))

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
                val item = iterator.next()
                if (cueSoundIds[item.key] != sampleId) continue
                iterator.remove()
                if (item.ignoreSetting || voiceModeChimeEnabled()) {
                    playLoadedCue(item.key)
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
        playCue(CueKey(selectedStyle, ConversationCue.Start))
    }

    override fun playConversationEnd() {
        playCue(CueKey(selectedStyle, ConversationCue.End))
    }

    fun previewConversationCue(style: VoiceChimeStyle) {
        cancelPreview()
        playCue(CueKey(style, ConversationCue.Start), ignoreSetting = true)
        val runnable = Runnable {
            previewRunnable = null
            playCue(CueKey(style, ConversationCue.End), ignoreSetting = true)
        }
        previewRunnable = runnable
        handler.postDelayed(runnable, PREVIEW_GAP_MILLIS)
    }

    fun cancelPreview() {
        previewRunnable?.let { handler.removeCallbacks(it) }
        previewRunnable = null
    }

    private fun playCue(key: CueKey, ignoreSetting: Boolean = false) {
        if (!ignoreSetting && !voiceModeChimeEnabled()) {
            pendingCues.clear()
            cancelPreview()
            return
        }
        val sound = cueSoundIds[key] ?: return
        if (sound in loadedCueIds) {
            playLoadedCue(key)
        } else if (pendingCues.none { it.key == key && it.ignoreSetting == ignoreSetting }) {
            pendingCues.add(PendingCue(key, ignoreSetting))
        }
    }

    private fun voiceModeChimeEnabled(): Boolean =
        preferences.getBoolean("nui.voiceModeChime", true)

    private fun playLoaded() {
        soundPool.play(soundId, VOLUME, VOLUME, 1, 0, 1f)
    }

    private fun playLoadedCue(key: CueKey) {
        val sound = cueSoundIds[key] ?: return
        cuePool.play(sound, CUE_VOLUME, CUE_VOLUME, 1, 0, 1f)
    }

    private fun cueResource(style: VoiceChimeStyle, cue: ConversationCue): Int =
        when (style) {
            VoiceChimeStyle.GLASS -> if (cue == ConversationCue.Start) {
                R.raw.voice_chime_glass_start
            } else {
                R.raw.voice_chime_glass_end
            }
            VoiceChimeStyle.WARM -> if (cue == ConversationCue.Start) {
                R.raw.voice_chime_warm_start
            } else {
                R.raw.voice_chime_warm_end
            }
            VoiceChimeStyle.MALLET -> if (cue == ConversationCue.Start) {
                R.raw.voice_chime_mallet_start
            } else {
                R.raw.voice_chime_mallet_end
            }
            VoiceChimeStyle.CLASSIC -> if (cue == ConversationCue.Start) {
                R.raw.voice_chime_classic_start
            } else {
                R.raw.voice_chime_classic_end
            }
        }

    private enum class ConversationCue {
        Start,
        End,
    }

    private companion object {
        const val VOLUME = 0.5f
        const val CUE_VOLUME = 0.85f
        const val PREVIEW_GAP_MILLIS = 400L
    }
}
