package io.github.signbridgeapp.signbridge

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.content.res.Configuration
import android.graphics.Bitmap
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.util.Locale

/**
 * Keeps listening for the home-screen widget. Android's speech recogniser runs here; every phrase goes to a
 * background Flutter engine (lib/widget_main.dart) that signs it and sends the drawn frames back to the widget.
 */
class ListenService : Service() {
    companion object {
        const val ACTION_START = "io.github.signbridgeapp.signbridge.START_LISTENING"
        const val ACTION_STOP = "io.github.signbridgeapp.signbridge.STOP_LISTENING"
        private const val ACTION_DEBUG_SPEECH = "io.github.signbridgeapp.signbridge.DEBUG_SPEECH"
        private const val CHANNEL = "listening"
        private const val NOTIFICATION_ID = 7
        private const val IDLE_LIMIT_MS = 5 * 60 * 1000L

        @Volatile
        var running = false
    }

    private val handler = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var recognizer: SpeechRecognizer? = null
    private var locale = Locale.getDefault().toLanguageTag()
    private var listening = false
    private var generation = 0
    private var restartPending = false
    private var lastSpeech = System.currentTimeMillis()
    private var debugReceiver: BroadcastReceiver? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopSelf()
            return START_NOT_STICKY
        }
        startForegroundNow()
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            // The first time, the microphone permission has to be granted in the app.
            startActivity(
                Intent(this, MainActivity::class.java).setAction(ACTION_LISTEN).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            stopSelf()
            return START_NOT_STICKY
        }
        if (!running) {
            running = true
            WidgetUi.render(this, live = true, text = getString(R.string.widget_listening))
            startEngine()
            registerDebugReceiver()
        }
        return START_NOT_STICKY
    }

    private fun startForegroundNow() {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL, getString(R.string.notification_title), NotificationManager.IMPORTANCE_LOW),
        )
        val stop = PendingIntent.getService(
            this, 4, Intent(this, ListenService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val open = PendingIntent.getActivity(
            this, 5, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE,
        )
        val notification: Notification = NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_widget_mic)
            .setContentTitle(getString(R.string.notification_title))
            .setContentIntent(open)
            .addAction(0, getString(R.string.notification_stop), stop)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun startEngine() {
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(applicationContext)
        loader.ensureInitializationComplete(applicationContext, null)
        val e = FlutterEngine(this)
        val ch = MethodChannel(e.dartExecutor.binaryMessenger, "signbridge/widget")
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "ready" -> {
                    locale = (call.argument<String>("locale") ?: locale).replace('_', '-')
                    val dark = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
                        Configuration.UI_MODE_NIGHT_YES
                    ch.invokeMethod("dark", dark)
                    startRecognizer()
                    result.success(null)
                }
                "frame" -> {
                    val width = call.argument<Int>("width")!!
                    val height = call.argument<Int>("height")!!
                    val bytes = call.argument<ByteArray>("rgba")!!
                    val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                    bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(bytes))
                    WidgetUi.frame(this, bitmap)
                    result.success(null)
                }
                "phrase" -> {
                    lastSpeech = System.currentTimeMillis()
                    WidgetUi.caption(this, call.argument<String>("spoken") ?: "")
                    result.success(null)
                }
                "notice" -> {
                    WidgetUi.caption(this, call.arguments as String)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        channel = ch
        e.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "package:signbridge/widget_main.dart", "widgetMain"),
        )
        engine = e
    }

    // The recogniser must be driven from the main thread. It ends after each silence, so it is restarted.
    private fun startRecognizer() {
        handler.post {
            if (!running) return@post
            if (!SpeechRecognizer.isRecognitionAvailable(this)) {
                WidgetUi.caption(this, "Speech recognition is not available on this phone.")
                return@post
            }
            if (System.currentTimeMillis() - lastSpeech > IDLE_LIMIT_MS) {
                stopSelf()
                return@post
            }
            // Destroying a recogniser makes it report ERROR_SERVER_DISCONNECTED. Events of an old one are ignored, or
            // they restart listening again and the sessions cancel each other.
            val gen = ++generation
            recognizer?.destroy()
            val r = SpeechRecognizer.createSpeechRecognizer(this)
            r.setRecognitionListener(listenerFor(gen))
            recognizer = r
            listening = true
            r.startListening(
                Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
                    .putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, packageName),
            )
        }
    }

    private fun restartSoon() {
        if (restartPending) return
        restartPending = true
        listening = false
        channel?.invokeMethod("endUtterance", null)
        handler.postDelayed({
            restartPending = false
            startRecognizer()
        }, 250)
    }

    private fun sendSpeech(text: String, final: Boolean) {
        if (text.isBlank()) return
        lastSpeech = System.currentTimeMillis()
        channel?.invokeMethod("speech", mapOf("text" to text, "final" to final))
    }

    private fun listenerFor(gen: Int) = object : RecognitionListener {
        private fun current() = gen == generation

        override fun onPartialResults(partialResults: Bundle?) {
            if (!current()) return
            partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                ?.let { sendSpeech(it, false) }
        }

        override fun onResults(results: Bundle?) {
            if (!current()) return
            Log.i("SignBridgeListen", "results")
            results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                ?.let { sendSpeech(it, true) }
            restartSoon()
        }

        override fun onError(error: Int) {
            if (!current()) return
            Log.i("SignBridgeListen", "error $error")
            if (error == SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS) {
                stopSelf()
            } else {
                // Silence and "no match" while waiting for somebody to talk are normal.
                restartSoon()
            }
        }

        override fun onReadyForSpeech(params: Bundle?) {
            if (current()) Log.i("SignBridgeListen", "ready")
        }

        override fun onBeginningOfSpeech() {}
        override fun onRmsChanged(rmsdB: Float) {}
        override fun onBufferReceived(buffer: ByteArray?) {}
        override fun onEndOfSpeech() {}
        override fun onEvent(eventType: Int, params: Bundle?) {}
    }

    // Profile and debug builds only: `adb shell am broadcast -a ...DEBUG_SPEECH --es text "..." --ez final false`
    // feeds speech without a microphone.
    private fun registerDebugReceiver() {
        if (!resources.getBoolean(R.bool.debug_speech)) return
        val r = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                sendSpeech(intent.getStringExtra("text") ?: "", intent.getBooleanExtra("final", false))
            }
        }
        ContextCompat.registerReceiver(this, r, IntentFilter(ACTION_DEBUG_SPEECH), ContextCompat.RECEIVER_EXPORTED)
        debugReceiver = r
    }

    override fun onDestroy() {
        running = false
        handler.removeCallbacksAndMessages(null)
        debugReceiver?.let { unregisterReceiver(it) }
        recognizer?.destroy()
        recognizer = null
        channel?.invokeMethod("stop", null)
        engine?.destroy()
        engine = null
        WidgetUi.render(this, live = false)
        super.onDestroy()
    }
}
