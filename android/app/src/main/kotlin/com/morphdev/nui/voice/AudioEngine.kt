package com.morphdev.nui.voice

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import androidx.core.content.ContextCompat
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

interface AudioCapture {
    fun start(onPcm: (ByteArray) -> Unit): Boolean
    fun stop()
    fun release()
}

interface AudioPlayback {
    fun play(pcm: ByteArray)
    fun renderedSamples(): Long
    fun truncateTo(audioEndMs: Long)
    fun stop()
    fun release()
}

class AndroidAudioCapture(
    private val context: Context,
) : AudioCapture {
    private var record: AudioRecord? = null
    private var thread: Thread? = null
    @Volatile private var running = false

    override fun start(onPcm: (ByteArray) -> Unit): Boolean {
        if (ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.RECORD_AUDIO,
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }
        val minimum = AudioRecord.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        val record = runCatching {
            AudioRecord.Builder()
                .setAudioSource(MediaRecorder.AudioSource.VOICE_COMMUNICATION)
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setSampleRate(SAMPLE_RATE)
                        .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .build(),
                )
                .setBufferSizeInBytes(maxOf(minimum, FRAME_BYTES * 4))
                .build()
        }.getOrNull()
        if (record == null || record.state != AudioRecord.STATE_INITIALIZED) {
            record?.release()
            return false
        }
        this.record = record
        running = true
        record.startRecording()
        thread = Thread {
            val buffer = ByteArray(FRAME_BYTES)
            while (running) {
                val read = record.read(buffer, 0, buffer.size)
                if (read > 0) {
                    onPcm(buffer.copyOf(read))
                }
            }
        }.also {
            it.name = "NuiAudioCapture"
            it.priority = Thread.MAX_PRIORITY
            it.start()
        }
        return true
    }

    override fun stop() {
        running = false
        thread?.join(500)
        thread = null
        record?.let {
            runCatching { it.stop() }
            it.release()
        }
        record = null
    }

    override fun release() {
        stop()
    }

    companion object {
        const val SAMPLE_RATE = 24_000
        const val FRAME_BYTES = 1_920
    }
}

class AndroidAudioPlayback : AudioPlayback {
    private val queue = LinkedBlockingQueue<ByteArray>()
    private val rendered = AtomicLong(0)
    private val running = AtomicBoolean(false)
    private var thread: Thread? = null
    @Volatile private var track: AudioTrack? = null

    override fun play(pcm: ByteArray) {
        if (pcm.isEmpty()) return
        queue.offer(pcm)
        ensureThread()
    }

    override fun renderedSamples(): Long = rendered.get()

    override fun truncateTo(audioEndMs: Long) {
        queue.clear()
        track?.let {
            runCatching { it.pause() }
            runCatching { it.flush() }
            // The player thread keeps its AudioTrack alive for the next
            // response, so resume it after the flush; otherwise subsequent
            // audio writes into a paused track.
            if (running.get()) runCatching { it.play() }
        }
        rendered.set(audioEndMs.coerceAtLeast(0) * 24)
    }

    override fun stop() {
        queue.clear()
        track?.let {
            runCatching { it.pause() }
            runCatching { it.flush() }
        }
        rendered.set(0)
    }

    override fun release() {
        stop()
        running.set(false)
        queue.offer(ByteArray(0))
        thread?.join(500)
        thread = null
        track?.release()
        track = null
    }

    private fun ensureThread() {
        if (running.getAndSet(true)) return
        thread = Thread {
            while (running.get()) {
                val data = queue.take()
                if (data.isEmpty()) break
                val track = ensureTrack()
                var offset = 0
                while (offset < data.size && running.get()) {
                    val written = track.write(data, offset, data.size - offset)
                    if (written < 0) break
                    rendered.addAndGet(written / 2L)
                    offset += written
                }
            }
            track?.release()
            track = null
        }.also {
            it.name = "NuiAudioPlayback"
            it.priority = Thread.MAX_PRIORITY
            it.start()
        }
    }

    private fun ensureTrack(): AudioTrack {
        track?.let { return it }
        val minimum = AudioTrack.getMinBufferSize(
            24_000,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        val created = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setSampleRate(24_000)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .build(),
            )
            .setTransferMode(AudioTrack.MODE_STREAM)
            .setBufferSizeInBytes(maxOf(minimum, 1_920 * 4))
            .build()
        created.play()
        track = created
        return created
    }
}
