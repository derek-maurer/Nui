package com.morphdev.nui.voice

// Streaming recognizer and PCM capture adapted from OpenCode for Android
// (anomalyco/opencode-android), MIT License. Copyright (c) 2026 Anomaly.
// See THIRD_PARTY_NOTICES.md.

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log
import androidx.annotation.RequiresApi
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.FileOutputStream
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale
import java.util.concurrent.LinkedBlockingQueue
import kotlin.math.log10
import kotlin.math.sqrt

/** 16-bit signed integer PCM, interleaved. */
private data class PcmFormat(val sampleRate: Int, val channelCount: Int)

private class PcmBuffer(val samples: ShortArray, val format: PcmFormat) {
    val frameLength: Int get() = if (format.channelCount > 0) samples.size / format.channelCount else 0
}

private interface PcmSink {
    fun yield(samples: ShortArray)
    fun finish()
}

/** Buffers microphone audio until the recognizer is ready, then streams it on. */
private class PcmInput {
    private val lock = Any()
    private val pending = ArrayList<PcmBuffer>()
    private var pendingFrames = 0L
    private var converter: PcmConverter? = null
    private var sink: PcmSink? = null
    private var ended = false
    private var discarded = false

    fun append(buffer: PcmBuffer) = synchronized(lock) {
        if (ended) return@synchronized
        val converter = converter
        val sink = sink
        if (converter != null && sink != null) {
            converter.convert(buffer)?.let(sink::yield)
        } else if (pendingFrames < MAX_PENDING_FRAMES) {
            pending += buffer
            pendingFrames += buffer.frameLength
        }
    }

    fun connect(converter: PcmConverter, sink: PcmSink) = synchronized(lock) {
        if (discarded) return@synchronized sink.finish()
        for (buffer in pending) converter.convert(buffer)?.let(sink::yield)
        pending.clear()
        pendingFrames = 0
        this.converter = converter
        this.sink = sink
        if (ended) sink.finish()
    }

    fun end() = synchronized(lock) {
        ended = true
        sink?.finish()
    }

    fun discard() = synchronized(lock) {
        pending.clear()
        pendingFrames = 0
        discarded = true
        ended = true
        sink?.finish()
    }

    private companion object {
        const val MAX_PENDING_FRAMES = 48_000L * 120
    }
}

/** Downmixes and linearly resamples microphone buffers to 16 kHz mono. */
private class PcmConverter(
    private val source: PcmFormat,
    targetSampleRate: Int = 16_000,
) {
    private val target = PcmFormat(if (targetSampleRate > 0) targetSampleRate else 16_000, 1)
    private val hasValidFormats = source.channelCount > 0 && source.sampleRate > 0
    private val step = if (hasValidFormats) source.sampleRate.toDouble() / target.sampleRate else 1.0
    private var position = 1.0
    private var previous = 0.0

    fun convert(buffer: PcmBuffer): ShortArray? {
        if (!hasValidFormats || buffer.format != source || buffer.frameLength <= 0) return null
        if (source == target) return buffer.samples
        val channels = source.channelCount
        val frames = buffer.frameLength
        val mono = DoubleArray(frames) { frame ->
            var sum = 0.0
            for (channel in 0 until channels) sum += buffer.samples[frame * channels + channel]
            sum / channels
        }
        if (source.sampleRate == target.sampleRate) return ShortArray(frames) { mono[it].toInt().toShort() }
        val out = ShortArray((frames / step).toInt() + 2)
        var count = 0
        var pos = position
        while (pos < frames && count < out.size) {
            val index = pos.toInt()
            val fraction = pos - index
            val before = if (index == 0) previous else mono[index - 1]
            val after = mono[index]
            out[count++] = (before + (after - before) * fraction).toInt().coerceIn(-32768, 32767).toShort()
            pos += step
        }
        position = pos - frames
        previous = mono[frames - 1]
        return if (count > 0) out.copyOf(count) else null
    }
}

/** Writes converted audio into the recognizer's pipe on its own thread. */
private class PcmPipeWriter(descriptor: ParcelFileDescriptor) : PcmSink {
    private val queue = LinkedBlockingQueue<ShortArray>()
    private val stream = FileOutputStream(descriptor.fileDescriptor)
    private val descriptor = descriptor

    @Volatile
    private var closed = false

    private val thread = Thread({
        try {
            while (true) {
                val samples = queue.take()
                if (samples === END || closed) break
                val bytes = ByteBuffer.allocate(samples.size * 2).order(ByteOrder.LITTLE_ENDIAN)
                bytes.asShortBuffer().put(samples)
                stream.write(bytes.array())
            }
        } catch (_: IOException) {
        } catch (_: InterruptedException) {
        }
        runCatching { stream.close() }
        runCatching { descriptor.close() }
    }, "nui-dictation-pipe").apply { start() }

    override fun yield(samples: ShortArray) {
        if (!closed) queue.put(samples)
    }

    override fun finish() {
        queue.put(END)
    }

    fun close() {
        closed = true
        queue.clear()
        queue.put(END)
    }

    private companion object {
        val END = ShortArray(0)
    }
}

@RequiresApi(33)
internal class AndroidStreamingDictation(
    context: Context,
    private val onPartial: (String) -> Unit,
    private val onFinal: (String) -> Unit,
    private val onError: (String) -> Unit,
    private val onLevel: (Float) -> Unit,
) {
    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val input = PcmInput()

    private var setupJob: Job? = null
    private var capture: Capture? = null
    private var recognizer: SpeechRecognizer? = null
    private var writer: PcmPipeWriter? = null
    private var readEnd: ParcelFileDescriptor? = null

    private var finalized = ""
    private var lastPartial = ""
    private var finished = false
    private var cancelled = false

    fun start() {
        if (finished || cancelled) return
        setupJob = scope.launch {
            try {
                val capture = withContext(Dispatchers.Default) { createCapture() }
                    ?: throw DictationStartError("Microphone could not start.")
                if (cancelled) {
                    capture.stop()
                    return@launch
                }
                this@AndroidStreamingDictation.capture = capture
                Log.i(TAG, "capture started format=${capture.format}")
                val choice = chooseRecognizer()
                Log.i(TAG, "recognizer choice=$choice")
                if (cancelled) return@launch
                startRecognizer(capture.format, choice)
            } catch (cancellation: CancellationException) {
                throw cancellation
            } catch (error: DictationStartError) {
                Log.w(TAG, "start failed: ${error.message}")
                fail(error.message ?: "Dictation could not start.")
            } catch (error: Exception) {
                Log.w(TAG, "start threw ${error.javaClass.simpleName}: ${error.message}")
                fail(error.message ?: "Dictation could not start.")
            }
        }
    }

    fun stop() {
        if (finished || cancelled) return
        Log.i(TAG, "stop requested")
        capture?.stop()
        input.end()
    }

    fun cancel() {
        if (cancelled) return
        Log.i(TAG, "cancel")
        cancelled = true
        finished = true
        setupJob?.cancel()
        setupJob = null
        cleanup(cancelRecognizer = true)
    }

    fun destroy() = cancel()

    @SuppressLint("MissingPermission")
    private fun createCapture(): Capture? {
        if (ContextCompat.checkSelfPermission(appContext, Manifest.permission.RECORD_AUDIO) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            throw DictationStartError("Microphone permission is required.")
        }
        val rates = intArrayOf(16_000, 48_000, 44_100)
        for (rate in rates) {
            val minimum = AudioRecord.getMinBufferSize(
                rate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            if (minimum <= 0) continue
            val record = try {
                AudioRecord.Builder()
                    .setAudioSource(MediaRecorder.AudioSource.VOICE_RECOGNITION)
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setSampleRate(rate)
                            .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                            .build(),
                    )
                    .setBufferSizeInBytes(maxOf(minimum * 2, BUFFER_FRAMES * 2 * 4))
                    .build()
            } catch (_: Exception) {
                continue
            }
            if (record.state != AudioRecord.STATE_INITIALIZED) {
                record.release()
                continue
            }
            try {
                record.startRecording()
            } catch (_: Exception) {
                record.release()
                continue
            }
            if (record.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                record.release()
                continue
            }
            return Capture(record, PcmFormat(rate, 1)).also { it.startReading() }
        }
        return null
    }

    private fun chooseRecognizer(): RecognizerChoice {
        val onDevice = SpeechRecognizer.isOnDeviceRecognitionAvailable(appContext)
        val available = SpeechRecognizer.isRecognitionAvailable(appContext)
        if (!onDevice && !available) {
            throw DictationStartError("Speech recognition is unavailable.")
        }
        // Prefer the default recognition service with EXTRA_PREFER_OFFLINE. On
        // Samsung the default service is already the on-device Soda engine,
        // while createOnDeviceSpeechRecognizer disconnects (ERROR_SERVER_DISCONNECTED);
        // only use the on-device constructor when no default service exists.
        // Avoid probing checkRecognitionSupport: destroying the probe
        // recognizer races the real one on Samsung's speech service.
        val useOnDevice = onDevice && !available
        return RecognizerChoice(
            language = Locale.getDefault().toLanguageTag(),
            onDevice = useOnDevice,
        )
    }

    private fun startRecognizer(format: PcmFormat, choice: RecognizerChoice) {
        if (cancelled || finished) return
        val speech = if (choice.onDevice) {
            SpeechRecognizer.createOnDeviceSpeechRecognizer(appContext)
        } else {
            SpeechRecognizer.createSpeechRecognizer(appContext)
        }
        recognizer = speech
        val pipe = ParcelFileDescriptor.createPipe()
        val read = pipe[0]
        val write = pipe[1]
        readEnd = read
        val pipeWriter = PcmPipeWriter(write)
        writer = pipeWriter
        speech.setRecognitionListener(
            object : RecognitionListener {
                private fun text(bundle: Bundle?): String? =
                    bundle?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()

                private fun combined(segment: String): String =
                    if (finalized.isEmpty()) segment else "$finalized $segment"

                private fun endWith(text: String) {
                    if (finished) return
                    finished = true
                    cleanup(cancelRecognizer = false)
                    if (!cancelled) onFinal(text.trim())
                }

                override fun onPartialResults(partialResults: Bundle?) {
                    val text = text(partialResults) ?: return
                    val merged = combined(text)
                    lastPartial = merged
                    if (!finished) onPartial(merged)
                }

                override fun onSegmentResults(segmentResults: Bundle) {
                    val text = text(segmentResults)?.takeIf { it.isNotBlank() } ?: return
                    finalized = combined(text)
                    if (!finished) onPartial(finalized)
                }

                override fun onEndOfSegmentedSession() = endWith(finalized.ifBlank { lastPartial })

                override fun onResults(results: Bundle?) {
                    text(results)?.takeIf { it.isNotBlank() }?.let {
                        finalized = combined(it)
                    }
                    endWith(finalized.ifBlank { lastPartial })
                }

                override fun onError(error: Int) {
                    Log.w(TAG, "recognizer error=$error")
                    when (error) {
                        SpeechRecognizer.ERROR_NO_MATCH,
                        SpeechRecognizer.ERROR_SPEECH_TIMEOUT,
                        SpeechRecognizer.ERROR_CLIENT -> endWith(finalized.ifBlank { lastPartial })
                        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS ->
                            fail("Microphone permission is required.")
                        SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED,
                        SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE ->
                            fail("This language is not supported for on-device dictation.")
                        SpeechRecognizer.ERROR_NETWORK,
                        SpeechRecognizer.ERROR_NETWORK_TIMEOUT ->
                            fail("Speech recognition needs a network connection.")
                        SpeechRecognizer.ERROR_RECOGNIZER_BUSY ->
                            fail("Speech recognition is busy.")
                        else -> fail("Speech recognition failed.")
                    }
                }

                override fun onReadyForSpeech(params: Bundle?) = Unit
                override fun onBeginningOfSpeech() = Unit
                override fun onRmsChanged(rmsdB: Float) = Unit
                override fun onBufferReceived(buffer: ByteArray?) = Unit
                override fun onEndOfSpeech() = Unit
                override fun onEvent(eventType: Int, params: Bundle?) = Unit
            },
        )
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE, choice.language)
            .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, read)
            .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1)
            .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
            .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, TARGET_SAMPLE_RATE)
            .putExtra(RecognizerIntent.EXTRA_SEGMENTED_SESSION, RecognizerIntent.EXTRA_AUDIO_SOURCE)
        Log.i(TAG, "startListening onDevice=${choice.onDevice} language=${choice.language}")
        try {
            speech.startListening(intent)
        } catch (error: Exception) {
            Log.w(TAG, "startListening threw ${error.javaClass.simpleName}: ${error.message}")
            fail("Dictation could not start.")
            return
        }
        input.connect(PcmConverter(format, TARGET_SAMPLE_RATE), pipeWriter)
    }

    private fun fail(message: String) {
        if (finished || cancelled) return
        Log.w(TAG, "fail: $message")
        finished = true
        cleanup(cancelRecognizer = true)
        if (!cancelled) onError(message)
    }

    private fun cleanup(cancelRecognizer: Boolean) {
        capture?.stop()
        capture = null
        input.discard()
        writer?.close()
        writer = null
        val speech = recognizer
        recognizer = null
        if (speech != null) {
            if (cancelRecognizer) runCatching { speech.cancel() }
            runCatching { speech.destroy() }
        }
        runCatching { readEnd?.close() }
        readEnd = null
        setupJob = null
    }

    private inner class Capture(
        private val record: AudioRecord,
        val format: PcmFormat,
    ) {
        private val lock = Any()
        private var stopped = false
        private var thread: Thread? = null

        fun startReading() {
            thread = Thread({
                val buffer = ShortArray(BUFFER_FRAMES * format.channelCount)
                while (!synchronized(lock) { stopped }) {
                    val read = record.read(buffer, 0, buffer.size, AudioRecord.READ_BLOCKING)
                    if (read > 0) {
                        val samples = buffer.copyOf(read)
                        level(samples)
                        input.append(PcmBuffer(samples, format))
                    } else if (read == AudioRecord.ERROR_DEAD_OBJECT || read < 0) {
                        Log.w(TAG, "capture read ended: $read")
                        break
                    }
                }
            }, "nui-dictation-capture").apply {
                priority = Thread.MAX_PRIORITY
                start()
            }
        }

        private fun level(samples: ShortArray) {
            if (samples.isEmpty()) return
            var sumSquares = 0.0
            for (sample in samples) {
                val normalized = sample / 32768.0
                sumSquares += normalized * normalized
            }
            val db = 20 * log10(sqrt(sumSquares / samples.size) + 1e-6)
            val normalizedLevel = ((db + 48) / 36).toFloat().coerceIn(0f, 1f)
            if (!synchronized(lock) { stopped }) {
                mainHandler.post { if (!cancelled) onLevel(normalizedLevel) }
            }
        }

        fun stop() {
            synchronized(lock) {
                if (stopped) return
                stopped = true
            }
            runCatching { record.stop() }
            thread?.join(500)
            record.release()
        }
    }

    private data class RecognizerChoice(val language: String, val onDevice: Boolean)

    private class DictationStartError(override val message: String) : Exception(message)

    private companion object {
        const val TAG = "NuiDictation"
        const val TARGET_SAMPLE_RATE = 16_000
        const val BUFFER_FRAMES = 1024
    }
}
