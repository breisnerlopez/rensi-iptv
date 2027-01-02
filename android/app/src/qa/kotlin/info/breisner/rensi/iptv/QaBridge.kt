package info.breisner.rensi.iptv

import android.app.Activity
import android.app.Application
import android.content.BroadcastReceiver
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Process
import android.os.SystemClock
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.InputDevice
import android.view.KeyCharacterMap
import android.view.KeyEvent
import com.ryanheise.audioservice.AudioServicePlugin
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

/**
 * Puente de órdenes de prueba. Solo se compila en la variante QA: en la app
 * real esta clase no existe y el lado Dart (lib/qa/) queda además eliminado
 * por `RENSI_QA`.
 *
 * Recoge los extras `qa_*` y los enlaces `rensi://qa/…` con los que se lanza
 * MainActivity, y se los entrega a Dart una sola vez. No los interpreta.
 */
object QaBridge : Application.ActivityLifecycleCallbacks {
    private const val CHANNEL = "info.breisner.rensi.iptv/qa"
    private const val TAG = "RENSI_QA"

    private val pending = ArrayDeque<Map<String, Any?>>()
    private var channel: MethodChannel? = null
    private var engine: FlutterEngine? = null
    private var current = WeakReference<Activity>(null)
    private lateinit var app: Context

    fun install(application: Application) {
        app = application
        application.registerActivityLifecycleCallbacks(this)
        application.registerActivityLifecycleCallbacks(info.breisner.rensi.iptv.sondas.SondaGrabar)
    }

    /** Encola lo que traiga [intent] y avisa a Dart si ya está escuchando. */
    fun offer(intent: Intent?) {
        intent ?: return
        val extras = HashMap<String, String>()
        intent.extras?.let { bundle ->
            for (key in bundle.keySet().filter { it.startsWith("qa_") }) {
                @Suppress("DEPRECATION")
                bundle.get(key)?.let { extras[key] = it.toString() }
            }
        }
        val uri = intent.data?.takeIf { it.scheme == "rensi" && it.host == "qa" }?.toString()
        if (extras.isEmpty() && uri == null) return
        // Consumido: MainActivity conserva este intent y se vería en cada onResume.
        extras.keys.forEach(intent::removeExtra)
        if (uri != null) intent.data = null
        pending.add(mapOf("extras" to extras, "uri" to uri))
        connect()
        channel?.invokeMethod("wake", null)
    }

    /**
     * Mantiene pulsada [key] (código o nombre, `DPAD_DOWN`) durante [ms] con la
     * cadencia del sistema: primera repetición a los 500 ms y después cada 50.
     * `input keyevent` no sabe hacerlo. [done] recibe si la tecla era válida.
     */
    private fun hold(key: String, ms: Long, done: (Boolean) -> Unit) {
        val code = key.toIntOrNull() ?: KeyEvent.keyCodeFromString("KEYCODE_" + key.uppercase())
        if (code <= 0 || current.get() == null) return done(false)
        val handler = Handler(Looper.getMainLooper())
        val down = SystemClock.uptimeMillis()
        fun send(action: Int, repeat: Int) {
            current.get()?.dispatchKeyEvent(
                KeyEvent(
                    down, SystemClock.uptimeMillis(), action, code, repeat, 0,
                    KeyCharacterMap.VIRTUAL_KEYBOARD, 0,
                    if (repeat > 0) KeyEvent.FLAG_LONG_PRESS else 0, InputDevice.SOURCE_DPAD,
                ),
            )
        }
        send(KeyEvent.ACTION_DOWN, 0)
        var repeat = 0
        val tick = object : Runnable {
            override fun run() {
                if (SystemClock.uptimeMillis() - down >= ms) {
                    send(KeyEvent.ACTION_UP, 0)
                    done(true)
                } else {
                    send(KeyEvent.ACTION_DOWN, ++repeat)
                    handler.postDelayed(this, minOf(50L, maxOf(1L, down + ms - SystemClock.uptimeMillis())))
                }
            }
        }
        handler.postDelayed(tick, minOf(500L, ms))
    }

    private fun connect() {
        // audio_service guarda en caché el motor de MainActivity, y lo destruye al
        // salir de la app aunque el proceso siga vivo: la siguiente apertura trae
        // otro. Sin motor las órdenes esperan en la cola.
        val live = FlutterEngineCache.getInstance().get(AudioServicePlugin.getFlutterEngineId())
        if (live === engine) return
        engine = live
        channel = null
        if (live == null) return
        channel = MethodChannel(live.dartExecutor.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "take" -> {
                        result.success(pending.toList())
                        pending.clear()
                    }
                    "log" -> {
                        Log.i(TAG, call.arguments as? String ?: "")
                        result.success(null)
                    }
                    "hold" -> hold(
                        call.argument<String>("key") ?: "",
                        call.argument<Number>("ms")?.toLong() ?: 0,
                        result::success,
                    )
                    "loseGlyphs" -> result.success(QaGlyphLoss.lose(call.arguments as? Int ?: 0))
                    "lostGlyphs" -> result.success(QaGlyphLoss.report())
                    "info" -> result.success(
                        mapOf(
                            "pkg" to app.packageName,
                            "abi" to if (Process.is64Bit()) Build.SUPPORTED_64_BIT_ABIS.firstOrNull()
                            else Build.SUPPORTED_32_BIT_ABIS.firstOrNull(),
                            "sdk" to Build.VERSION.SDK_INT,
                            "model" to Build.MODEL,
                            "externalDir" to app.getExternalFilesDir(null)?.path,
                            "uptimeMs" to SystemClock.elapsedRealtime() - Process.getStartElapsedRealtime(),
                        ),
                    )
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onActivityCreated(activity: Activity, state: Bundle?) {
        // Recreada por el sistema: su intent es el del lanzamiento original y ya se atendió.
        if (activity !is MainActivity || state == null) return
        activity.intent?.let { old ->
            old.extras?.keySet()?.filter { it.startsWith("qa_") }?.forEach(old::removeExtra)
            if (old.data?.host == "qa") old.data = null
        }
    }

    override fun onActivityResumed(activity: Activity) {
        if (activity !is MainActivity) return
        current = WeakReference(activity)
        connect()
        val replayed =
            ((activity.intent?.flags ?: 0) and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0
        if (!replayed) offer(activity.intent)
        // Siempre: al volver también se busca un qa-seed.json nuevo.
        channel?.invokeMethod("wake", null)
    }

    override fun onActivityStarted(activity: Activity) {}
    override fun onActivityPaused(activity: Activity) {}
    override fun onActivityStopped(activity: Activity) {}
    override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) {}
    override fun onActivityDestroyed(activity: Activity) {}
}

class QaCommandReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = QaBridge.offer(intent)
}

/** Sin datos: un ContentProvider es lo primero que Android crea en el proceso. */
class QaInitProvider : ContentProvider() {
    override fun onCreate(): Boolean {
        (context?.applicationContext as? Application)?.let(QaBridge::install)
        context?.let(QaGlyphLoss::install)
        return true
    }

    override fun query(u: Uri, p: Array<String>?, s: String?, a: Array<String>?, o: String?): Cursor? = null
    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, s: String?, a: Array<String>?): Int = 0
    override fun update(uri: Uri, v: ContentValues?, s: String?, a: Array<String>?): Int = 0
}
