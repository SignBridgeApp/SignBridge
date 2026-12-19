package io.github.signbridgeapp.signbridge

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context

/** Home-screen widget: tap to listen, then the signer plays inside the widget while people talk. */
class SignBridgeWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        WidgetUi.render(context, live = ListenService.running)
    }
}
