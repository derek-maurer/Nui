package com.morphdev.OpenNativeUI

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.service.quicksettings.TileService
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import com.morphdev.OpenNativeUI.core.voice.StandardVoiceStatus

/** Commands from the ongoing voice notification. */
object VoiceSessionBridge {
    var onToggleMute: (() -> Unit)? = null
    var onEnd: (() -> Unit)? = null
}

/**
 * Keeps a voice session alive while the app is backgrounded. The audio itself
 * remains owned by the active controller; this service supplies the system
 * foreground state, the Lock Screen notification, and its mute/end actions.
 */
class VoiceSessionService : Service() {
    companion object {
        private const val CHANNEL_ID = "nui_voice_session"
        private const val NOTIFICATION_ID = 4102

        const val ACTION_START = "com.morphdev.OpenNativeUI.voice.START"
        const val ACTION_UPDATE = "com.morphdev.OpenNativeUI.voice.UPDATE"
        const val ACTION_STOP = "com.morphdev.OpenNativeUI.voice.STOP"
        const val ACTION_TOGGLE_MUTE = "com.morphdev.OpenNativeUI.voice.TOGGLE_MUTE"
        const val ACTION_END = "com.morphdev.OpenNativeUI.voice.END"

        private const val EXTRA_MODE = "mode"
        private const val EXTRA_STATUS = "status"
        private const val EXTRA_MUTED = "muted"

        @Volatile
        var isActive: Boolean = false
            private set

        fun start(
            context: Context,
            mode: String,
            status: String = "Listening",
            muted: Boolean = false,
        ) {
            val intent = Intent(context, VoiceSessionService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_MODE, mode)
                putExtra(EXTRA_STATUS, status)
                putExtra(EXTRA_MUTED, muted)
            }
            ContextCompat.startForegroundService(context, intent)
        }

        fun update(context: Context, status: String, muted: Boolean) {
            if (!isActive) return
            val intent = Intent(context, VoiceSessionService::class.java).apply {
                action = ACTION_UPDATE
                putExtra(EXTRA_STATUS, status)
                putExtra(EXTRA_MUTED, muted)
            }
            context.startService(intent)
        }

        fun stop(context: Context) {
            if (!isActive) return
            val intent = Intent(context, VoiceSessionService::class.java).apply {
                action = ACTION_STOP
            }
            context.startService(intent)
        }
    }

    private var mode = "standard"
    private var status = "Listening"
    private var muted = false
    private var startedAt = System.currentTimeMillis()

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> {
                mode = intent.getStringExtra(EXTRA_MODE) ?: "standard"
                status = intent.getStringExtra(EXTRA_STATUS) ?: "Listening"
                muted = intent.getBooleanExtra(EXTRA_MUTED, false)
                startedAt = System.currentTimeMillis()
                isActive = true
                startInForeground()
                refreshTile()
            }
            ACTION_UPDATE -> {
                status = intent.getStringExtra(EXTRA_STATUS) ?: status
                muted = intent.getBooleanExtra(EXTRA_MUTED, muted)
                updateNotification()
                refreshTile()
            }
            ACTION_TOGGLE_MUTE -> VoiceSessionBridge.onToggleMute?.invoke()
            ACTION_END -> {
                VoiceSessionBridge.onEnd?.invoke()
                finishSession()
            }
            ACTION_STOP -> finishSession()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        isActive = false
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun startInForeground() {
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= 30) {
            ServiceCompat.startForeground(
                this,
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < 26) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            getString(R.string.voice_session_channel),
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = getString(R.string.voice_session_channel_description)
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setSound(null, null)
            enableVibration(false)
        }
        manager.createNotificationChannel(channel)
    }

    @SuppressLint("MissingPermission")
    private fun updateNotification() {
        if (!isActive) return
        NotificationManagerCompat.from(this).notify(NOTIFICATION_ID, buildNotification())
    }

    private fun buildNotification(): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            action = Intent.ACTION_MAIN
            addCategory(Intent.CATEGORY_LAUNCHER)
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val open = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val toggle = PendingIntent.getService(
            this,
            1,
            Intent(this, VoiceSessionService::class.java).setAction(ACTION_TOGGLE_MUTE),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val end = PendingIntent.getService(
            this,
            2,
            Intent(this, VoiceSessionService::class.java).setAction(ACTION_END),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_voice_notification)
            .setContentTitle(
                if (mode == "realtime") "Nui Realtime voice" else "Nui voice",
            )
            .setContentText(status)
            .setSubText(if (mode == "realtime") "Realtime" else "Hands-free")
            .setContentIntent(open)
            .setOngoing(true)
            .setRequestPromotedOngoing(true)
            .setShortCriticalText(status)
            .setOnlyAlertOnce(true)
            .setShowWhen(true)
            .setWhen(startedAt)
            .setUsesChronometer(true)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setSilent(true)
            .setColor(0xFF43CDBC.toInt())
            .addAction(0, if (muted) "Unmute" else "Mute", toggle)
            .addAction(0, "End", end)
            .build()
    }

    private fun finishSession() {
        isActive = false
        VoiceSessionBridge.onToggleMute = null
        VoiceSessionBridge.onEnd = null
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        refreshTile()
        stopSelf()
    }

    private fun refreshTile() {
        TileService.requestListeningState(
            this,
            ComponentName(this, VoiceTileService::class.java),
        )
    }
}

fun standardVoiceStatusLabel(status: StandardVoiceStatus): String = when (status) {
    StandardVoiceStatus.Off -> "Voice ended"
    StandardVoiceStatus.Starting -> "Connecting…"
    StandardVoiceStatus.Listening -> "Listening"
    StandardVoiceStatus.Thinking -> "Thinking…"
    StandardVoiceStatus.Speaking -> "Speaking"
    StandardVoiceStatus.Paused -> "Paused"
    StandardVoiceStatus.WaitingForDecision -> "Waiting for you"
    is StandardVoiceStatus.Failed -> "Voice error"
}
