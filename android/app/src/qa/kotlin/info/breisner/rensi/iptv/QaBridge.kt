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
import android.util.Log
import com.ryanheise.audioservice.AudioServicePlugin
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel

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
    private lateinit var app: Context

    fun install(application: Application) {
        app = application
        application.registerActivityLifecycleCallbacks(this)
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
        channel?.invokeMethod("wake", null)
    }

    private fun connect() {
        if (channel != null) return
        // audio_service guarda en caché el motor que usa MainActivity y sobrevive a ella.
        val engine =
            FlutterEngineCache.getInstance().get(AudioServicePlugin.getFlutterEngineId()) ?: return
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).apply {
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
        connect()
        val replayed =
            ((activity.intent?.flags ?: 0) and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0
        if (!replayed) offer(activity.intent)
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
        return true
    }

    override fun query(u: Uri, p: Array<String>?, s: String?, a: Array<String>?, o: String?): Cursor? = null
    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, s: String?, a: Array<String>?): Int = 0
    override fun update(uri: Uri, v: ContentValues?, s: String?, a: Array<String>?): Int = 0
}
