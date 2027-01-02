package info.breisner.rensi.iptv.recording

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Lado Android de lib/services/recording_keep_alive.dart. */
class RecordingPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, RecordingService.Listener {
    private lateinit var context: Context
    private var channel: MethodChannel? = null
    private val handler = Handler(Looper.getMainLooper())
    // Se pidió arrancar y aún no se ha parado (el servicio tarda en contarlo).
    private var asked = false
    // Quien espera saber si el servicio llegó a ponerse en primer plano.
    private var waiting: MethodChannel.Result? = null
    private val giveUp = Runnable { answer(RecordingService.running) }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        // Un motor nuevo no graba nada: lo que quede de antes es un resto.
        clear()
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler(this@RecordingPlugin)
        }
        RecordingService.listener = this
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        if (RecordingService.listener === this) RecordingService.listener = null
        answer(false)
        channel?.setMethodCallHandler(null)
        channel = null
        // Sin motor no hay relevo ni quien lo pare: el servicio no se queda solo.
        if (asked || RecordingService.running) stop() else clear()
    }

    override fun onStopRequested() = tell("stopRequested")

    override fun onStarted(ok: Boolean) {
        if (!ok) asked = false
        answer(ok)
    }

    override fun onLost() {
        asked = false
        answer(false)
        tell("lost")
    }

    private fun tell(event: String) {
        try {
            channel?.invokeMethod(event, null)
        } catch (_: Throwable) {
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> start(call, result)
            "update" -> result.success(send(RecordingService.ACTION_UPDATE, call))
            "beat" -> {
                // Dart late pero ya no graba nada: no hay nada que mantener.
                if ((call.argument<Number>("count") ?: 1).toInt() <= 0) {
                    stop()
                    result.success(false)
                } else {
                    result.success(send(RecordingService.ACTION_BEAT, null))
                }
            }
            "stop" -> {
                stop()
                result.success(null)
            }
            "running" -> result.success(RecordingService.running)
            else -> result.notImplemented()
        }
    }

    /**
     * Responde cuando el servicio confirma que está en primer plano (o que no
     * pudo), no cuando Android acepta la petición.
     */
    private fun start(call: MethodCall, result: MethodChannel.Result) {
        if (RecordingService.running) {
            result.success(send(RecordingService.ACTION_UPDATE, call))
            return
        }
        answer(false) // una petición anterior sin respuesta
        val intent = filled(RecordingService.ACTION_START, call)
        val sent = try {
            // Con la app delante basta, y no obliga a nada si luego se para.
            context.startService(intent)
            true
        } catch (_: IllegalStateException) {
            // Con la app detrás: hasta Android 11 aún se puede así.
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                    true
                } else {
                    false
                }
            } catch (e: Exception) {
                // Android 12+ no deja arrancarlo con la app detrás.
                Log.w(TAG, "recording service: ${e.javaClass.simpleName}")
                false
            }
        } catch (e: Exception) {
            Log.w(TAG, "recording service: ${e.javaClass.simpleName}")
            false
        }
        if (!sent) {
            result.success(false)
            return
        }
        asked = true
        waiting = result
        handler.postDelayed(giveUp, CONFIRM_MS)
    }

    private fun answer(ok: Boolean) {
        handler.removeCallbacks(giveUp)
        val to = waiting ?: return
        waiting = null
        try {
            to.success(ok)
        } catch (_: Throwable) {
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
        answer(false)
        if (!asked && !RecordingService.running) return
        asked = false
        // Por el propio servicio, que sabe que lo pide Dart y atiende antes un
        // arranque que aún esté en cola.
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
        /** Lo que se espera a que el servicio confirme el arranque. */
        const val CONFIRM_MS = 5_000L
    }
}
