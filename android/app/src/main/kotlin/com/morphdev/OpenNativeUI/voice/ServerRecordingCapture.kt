package com.morphdev.OpenNativeUI.voice

import android.content.Context
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import com.morphdev.OpenNativeUI.core.voice.ServerAudioCapturePort
import java.io.File
import kotlin.math.log10
import kotlin.math.max

/** MediaRecorder-based capture for server STT with dBFS metering. */
class MediaRecorderServerCapture(
    private val context: Context,
) : ServerAudioCapturePort {
    private val handler = Handler(Looper.getMainLooper())
    private var recorder: MediaRecorder? = null
    private var file: File? = null
    private var onLevel: ((Double) -> Unit)? = null
    private var sampling = false

    override fun start(onLevel: (Double) -> Unit) {
        cancel()
        val output = File(context.cacheDir, "nui-stt-${System.currentTimeMillis()}.m4a")
        val recorder = createRecorder().apply {
            setAudioSource(MediaRecorder.AudioSource.VOICE_RECOGNITION)
            setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            setAudioSamplingRate(16_000)
            setAudioChannels(1)
            setAudioEncodingBitRate(64_000)
            setOutputFile(output.absolutePath)
            prepare()
            start()
        }
        this.recorder = recorder
        this.file = output
        this.onLevel = onLevel
        sampling = true
        scheduleSample()
    }

    override fun stop(): ByteArray? {
        sampling = false
        handler.removeCallbacksAndMessages(null)
        val recorder = recorder ?: return null
        this.recorder = null
        val output = file
        file = null
        onLevel = null
        val bytes = try {
            recorder.stop()
            output?.takeIf { it.exists() }?.readBytes()
        } catch (_: RuntimeException) {
            null
        } finally {
            recorder.release()
            output?.delete()
        }
        return bytes
    }

    override fun cancel() {
        sampling = false
        handler.removeCallbacksAndMessages(null)
        val current = recorder
        current?.let {
            runCatching { it.stop() }
            runCatching { it.release() }
        }
        recorder = null
        file?.delete()
        file = null
        onLevel = null
    }

    private fun scheduleSample() {
        if (!sampling) return
        handler.postDelayed(
            {
                val recorder = recorder
                if (!sampling || recorder == null) return@postDelayed
                val amplitude = runCatching { recorder.maxAmplitude }.getOrDefault(0)
                val level = if (amplitude <= 0) {
                    -160.0
                } else {
                    max(-160.0, 20.0 * log10(amplitude / 32_767.0))
                }
                onLevel?.invoke(level)
                scheduleSample()
            },
            120,
        )
    }

    @Suppress("DEPRECATION")
    private fun createRecorder(): MediaRecorder =
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
            MediaRecorder(context)
        } else {
            MediaRecorder()
        }
}
