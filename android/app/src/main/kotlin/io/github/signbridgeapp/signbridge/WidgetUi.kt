package io.github.signbridgeapp.signbridge

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.view.View
import android.widget.RemoteViews

/** Draws the home-screen widget: a tap-to-listen card, or the live signer while ListenService runs. */
object WidgetUi {
    private fun ids(context: Context): IntArray {
        val manager = AppWidgetManager.getInstance(context)
        return manager.getAppWidgetIds(ComponentName(context, SignBridgeWidget::class.java))
    }

    private fun flags() = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE

    private fun startIntent(context: Context): PendingIntent =
        PendingIntent.getForegroundService(
            context, 1, Intent(context, ListenService::class.java).setAction(ListenService.ACTION_START), flags(),
        )

    private fun stopIntent(context: Context): PendingIntent =
        PendingIntent.getService(
            context, 2, Intent(context, ListenService::class.java).setAction(ListenService.ACTION_STOP), flags(),
        )

    private fun openApp(context: Context): PendingIntent =
        PendingIntent.getActivity(
            context, 3, Intent(context, MainActivity::class.java).setAction(ACTION_LISTEN).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), flags(),
        )

    /** Full update of every placed widget for the current state. */
    fun render(context: Context, live: Boolean, text: String = "") {
        val manager = AppWidgetManager.getInstance(context)
        for (id in ids(context)) {
            val views = RemoteViews(context.packageName, R.layout.widget_listen)
            if (live) {
                views.setViewVisibility(R.id.widget_idle, View.GONE)
                views.setViewVisibility(R.id.widget_frame, View.VISIBLE)
                views.setViewVisibility(R.id.widget_text, View.VISIBLE)
                views.setViewVisibility(R.id.widget_stop, View.VISIBLE)
                views.setTextViewText(R.id.widget_text, text)
                views.setOnClickPendingIntent(R.id.widget_root, openApp(context))
                views.setOnClickPendingIntent(R.id.widget_stop, stopIntent(context))
            } else {
                views.setViewVisibility(R.id.widget_idle, View.VISIBLE)
                views.setViewVisibility(R.id.widget_frame, View.GONE)
                views.setViewVisibility(R.id.widget_text, View.GONE)
                views.setViewVisibility(R.id.widget_stop, View.GONE)
                views.setOnClickPendingIntent(R.id.widget_root, startIntent(context))
            }
            manager.updateAppWidget(id, views)
        }
    }

    /** Cheap update while live: only the picture or the caption changes. */
    fun frame(context: Context, bitmap: Bitmap) {
        val manager = AppWidgetManager.getInstance(context)
        for (id in ids(context)) {
            val views = RemoteViews(context.packageName, R.layout.widget_listen)
            views.setImageViewBitmap(R.id.widget_frame, bitmap)
            manager.partiallyUpdateAppWidget(id, views)
        }
    }

    fun caption(context: Context, text: String) {
        val manager = AppWidgetManager.getInstance(context)
        for (id in ids(context)) {
            val views = RemoteViews(context.packageName, R.layout.widget_listen)
            views.setTextViewText(R.id.widget_text, text)
            manager.partiallyUpdateAppWidget(id, views)
        }
    }
}
