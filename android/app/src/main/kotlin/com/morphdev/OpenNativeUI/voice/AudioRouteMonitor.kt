package com.morphdev.OpenNativeUI.voice

import android.content.Context
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Handler
import android.os.Looper

/** Observes output/input device changes for an active Realtime call. */
interface AudioRouteMonitor {
    fun start(onChanged: () -> Unit, onLost: () -> Unit)
    fun stop()
}

class AndroidAudioRouteMonitor(context: Context) : AudioRouteMonitor {
    private val audioManager =
        context.applicationContext.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private var callback: AudioDeviceCallback? = null

    override fun start(onChanged: () -> Unit, onLost: () -> Unit) {
        stop()
        val registered = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) {
                onChanged()
            }

            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) {
                val outputs = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
                if (outputs.isEmpty()) onLost() else onChanged()
            }
        }
        callback = registered
        runCatching {
            audioManager.registerAudioDeviceCallback(registered, Handler(Looper.getMainLooper()))
        }
    }

    override fun stop() {
        val registered = callback ?: return
        runCatching { audioManager.unregisterAudioDeviceCallback(registered) }
        callback = null
    }
}
