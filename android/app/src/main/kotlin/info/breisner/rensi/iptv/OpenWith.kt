package info.breisner.rensi.iptv

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import kotlin.concurrent.thread

/**
 * «Abrir con Rensi»: una lista .m3u o un vídeo que llega de otra app (gestor de
 * archivos, navegador, mensajería).
 *
 * A Dart viaja un mapa con `uri`, `mime` y `name`; él decide qué es. El permiso
 * para leer un `content://` es de esta actividad: por eso los bytes de una lista
 * se leen aquí (`read`). El vídeo lo abre el reproductor directamente.
 */
class OpenWith {
    private var context: Context? = null
    private var channel: MethodChannel? = null

    /** Lo que Dart aún no ha recogido; se entrega una sola vez. */
    private var pending: Map<String, String?>? = null

    /** [launch] es el Intent que abrió la app, o null si el sistema lo repite. */
    fun attach(context: Context, engine: FlutterEngine, launch: Intent?) {
        this.context = context
        requestOf(launch)?.let { pending = it }
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "take" -> {
                        result.success(pending)
                        pending = null
                    }
                    "read" -> read(context, call.arguments as? String, result)
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun onNewIntent(intent: Intent) {
        val request = requestOf(intent) ?: return
        val channel = channel
        if (channel == null) {
            pending = request
            return
        }
        channel.invokeMethod("open", request, object : MethodChannel.Result {
            override fun success(result: Any?) {}
            override fun error(code: String, message: String?, details: Any?) {}
            override fun notImplemented() {
                pending = request
            }
        })
    }

    private fun requestOf(intent: Intent?): Map<String, String?>? {
        if (intent?.action != Intent.ACTION_VIEW) return null
        val data = intent.data ?: return null
        if (data.scheme?.lowercase() !in SCHEMES) return null
        return mapOf(
            "uri" to data.toString(),
            "mime" to intent.type,
            "name" to nameOf(data),
        )
    }

    private fun nameOf(uri: Uri): String? {
        if (uri.scheme == "content") {
            try {
                context?.contentResolver
                    ?.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { if (it.moveToFirst()) return it.getString(0) }
            } catch (_: Exception) {
                // Un proveedor ajeno puede fallar de cualquier manera.
            }
        }
        return uri.lastPathSegment
    }

    private fun read(context: Context, uri: String?, result: MethodChannel.Result) {
        val main = Handler(Looper.getMainLooper())
        thread(name = "abrir-con") {
            val bytes = try {
                context.contentResolver.openInputStream(Uri.parse(uri))?.use { input ->
                    val out = ByteArrayOutputStream()
                    val buffer = ByteArray(64 * 1024)
                    while (out.size() <= MAX_BYTES) {
                        val n = input.read(buffer)
                        if (n < 0) break
                        out.write(buffer, 0, n)
                    }
                    if (out.size() > MAX_BYTES) null else out.toByteArray()
                }
            } catch (_: Throwable) {
                null
            }
            main.post { result.success(bytes) }
        }
    }

    private companion object {
        const val CHANNEL = "info.breisner.rensi.iptv/openwith"
        const val MAX_BYTES = 64 * 1024 * 1024
        val SCHEMES = setOf("content", "file", "http", "https")
    }
}
