package io.github.signbridgeapp.signbridge

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

const val ACTION_LISTEN = "io.github.signbridgeapp.signbridge.LISTEN"

/** Tells the Dart side when the app was opened from the home-screen widget or the launcher shortcut. */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pending: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pending = consume(intent)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "signbridge/launch").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "initialAction") {
                    result.success(pending)
                    pending = null
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    // The app uses the microphone itself while it is on screen.
    override fun onResume() {
        super.onResume()
        if (ListenService.running) {
            startService(Intent(this, ListenService::class.java).setAction(ListenService.ACTION_STOP))
        } else {
            // Also refreshes placed widgets after an app update.
            WidgetUi.render(this, live = false)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        consume(intent)?.let { channel?.invokeMethod("action", it) }
    }

    // Clearing the action stops a recreated activity from replaying it.
    private fun consume(intent: Intent?): String? {
        if (intent?.action != ACTION_LISTEN) return null
        intent.action = null
        return "listen"
    }
}
