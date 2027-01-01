package info.breisner.rensi.iptv.recording

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Lado Android de lib/services/recording_keep_alive.dart. */
class RecordingPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var context: Context
    private var channel: MethodChannel? = null
    // Se pidió arrancar y aún no se ha parado (el servicio tarda en contarlo).
    private var asked = false
    private val stopRequested: () -> Unit = {
        try {
            channel?.invokeMethod("stopRequested", null)
        } catch (_: Throwable) {
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        // Un motor nuevo no graba nada: lo que quede de antes es un resto.
        clear()
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler(this@RecordingPlugin)
        }
        RecordingService.onStopRequested = stopRequested
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        if (RecordingService.onStopRequested === stopRequested) {
            RecordingService.onStopRequested = null
        }
        channel?.setMethodCallHandler(null)
        channel = null
        // Sin motor no hay relevo ni quien lo pare: el servicio no se queda solo.
        clear()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> result.success(start(call))
            "update" -> result.success(send(RecordingService.ACTION_UPDATE, call))
            "beat" -> result.success(send(RecordingService.ACTION_BEAT, null))
            "stop" -> {
                stop()
                result.success(null)
            }
            "running" -> result.success(RecordingService.running)
            else -> result.notImplemented()
        }
    }

    private fun start(call: MethodCall): Boolean {
        if (RecordingService.running) return send(RecordingService.ACTION_UPDATE, call)
        return try {
            val intent = filled(RecordingService.ACTION_START, call)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
            asked = true
            true
        } catch (e: Exception) {
            // Android 12+ no deja arrancarlo con la app detrás.
            Log.w(TAG, "recording service: ${e.javaClass.simpleName}")
            false
        }
    }

    /** Solo a un servicio ya en marcha: nunca lo arranca. */
    private fun send(action: String, call: MethodCall?): Boolean {
        if (!RecordingService.running) return false
        return try {
            context.startService(filled(action, call))
            true
        } catch (e: Exception) {
            Log.w(TAG, "recording service: ${e.javaClass.simpleName}")
            false
        }
    }

    private fun stop() {
        if (!asked && !RecordingService.running) return
        asked = false
        // Por el propio servicio: pararlo desde fuera justo después de
        // startForegroundService hace que Android cierre la app.
        try {
            context.startService(RecordingService.intent(context, RecordingService.ACTION_STOP))
        } catch (_: Exception) {
            // Con la app detrás y el servicio ya parado no se puede ni hace falta.
            clear()
        }
    }

    private fun clear() {
        try {
            context.stopService(Intent(context, RecordingService::class.java))
            context.getSystemService(NotificationManager::class.java)
                ?.cancel(RecordingService.NOTIFICATION_ID)
        } catch (_: Throwable) {
        }
    }

    private fun filled(action: String, call: MethodCall?): Intent {
        val intent = RecordingService.intent(context, action)
        if (call == null) return intent
        for (key in listOf(
            RecordingService.EXTRA_TITLE,
            RecordingService.EXTRA_TEXT,
            RecordingService.EXTRA_STOP,
            RecordingService.EXTRA_CHANNEL,
            RecordingService.EXTRA_CHANNEL_DESC,
        )) {
            intent.putExtra(key, call.argument<String>(key))
        }
        intent.putExtra(
            RecordingService.EXTRA_SECONDS,
            (call.argument<Number>(RecordingService.EXTRA_SECONDS) ?: 0).toLong(),
        )
        return intent
    }

    private companion object {
        const val TAG = "RENSI_NATIVE"
        const val CHANNEL = "info.breisner.rensi.iptv/recording"
    }
}
