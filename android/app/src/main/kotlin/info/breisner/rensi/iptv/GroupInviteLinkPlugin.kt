package info.breisner.rensi.iptv

import android.content.Intent
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry

/**
 * `rensi://grupo?c=CÓDIGO`: el botón «Abrir en Rensi» de la página de
 * invitación (docs/invitar). Entrega a Dart SOLO el código, ya comprobada su
 * forma, y una vez; Dart abre «Unirme con un código» con él puesto y la
 * persona decide. El código nunca se escribe en el registro.
 */
class GroupInviteLinkPlugin :
    FlutterPlugin,
    ActivityAware,
    MethodChannel.MethodCallHandler,
    PluginRegistry.NewIntentListener {

    private var channel: MethodChannel? = null
    private var binding: ActivityPluginBinding? = null
    private var pending: String? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler(this@GroupInviteLinkPlugin)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "take" -> {
                val code = pending
                pending = null
                result.success(code)
            }
            else -> result.notImplemented()
        }
    }

    override fun onNewIntent(intent: Intent): Boolean {
        val code = codeOf(intent) ?: return false
        pending = code
        channel?.invokeMethod("onLink", null)
        return true
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addOnNewIntentListener(this)
        // Una actividad que el sistema vuelve a crear trae el intent de
        // antes: nadie ha pedido abrir «Unirme» otra vez. El mismo criterio
        // que MainActivity usa con los demás enlaces (`replayed`).
        val replayed = (binding.activity as? MainActivity)?.restoredFromState == true
        if (!replayed) codeOf(binding.activity.intent)?.let { pending = it }
    }

    override fun onDetachedFromActivity() {
        binding?.removeOnNewIntentListener(this)
        binding = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        // El mismo intent de antes: solo hay que volver a escuchar.
        this.binding = binding
        binding.addOnNewIntentListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    companion object {
        const val CHANNEL = "info.breisner.rensi.iptv/groupinvite"

        // Doce letras o cifras en bloques de cuatro, con o sin guiones. Dart
        // lo vuelve a comprobar contra su alfabeto (`GroupCode.parse`).
        private val SHAPE = Regex("^[0-9A-Za-z]{4}(-?[0-9A-Za-z]{4}){2}$")

        fun codeOf(intent: Intent?): String? {
            val data = intent?.data ?: return null
            if (intent.action != Intent.ACTION_VIEW) return null
            if (data.scheme != "rensi" || data.host != "grupo") return null
            // Reabierta desde Recientes: vuelve el intent viejo, nadie lo pidió.
            if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
            val code = try {
                data.getQueryParameter("c")
            } catch (_: Exception) {
                null
            } ?: return null
            return code.takeIf { SHAPE.matches(it) }
        }
    }
}
