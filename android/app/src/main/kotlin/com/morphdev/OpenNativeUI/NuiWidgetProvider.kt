package com.morphdev.OpenNativeUI

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.RemoteViews

/** Home-screen shortcut into a new Nui chat, matching the iOS widget. */
class NuiWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val views = RemoteViews(context.packageName, R.layout.nui_widget)
        val intent = Intent(
            Intent.ACTION_VIEW,
            Uri.parse("opennativeui://new-chat"),
            context,
            MainActivity::class.java,
        )
        val pending = PendingIntent.getActivity(
            context,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        views.setOnClickPendingIntent(R.id.nui_widget_new_chat, pending)

        val voiceIntent = Intent(
            Intent.ACTION_VIEW,
            Uri.parse("opennativeui://voice"),
            context,
            MainActivity::class.java,
        )
        val voicePending = PendingIntent.getActivity(
            context,
            1,
            voiceIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        views.setOnClickPendingIntent(R.id.nui_widget_voice, voicePending)

        appWidgetManager.updateAppWidget(appWidgetIds, views)
    }
}
