package info.breisner.rensi.iptv

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.concurrent.thread

/**
 * «Abrir con Rensi»: una lista .m3u o un vídeo que llega de otra app (gestor de
 * archivos, navegador, mensajería).
 *
 * A Dart viaja un mapa con `uri`, `mime` y `name`; él decide qué es. El permiso
 * para leer un `content://` es de esta actividad: por eso los bytes de una lista
 * se leen aquí (`read`). El vídeo lo abre el reproductor directamente.
 *
 * Cualquier app puede mandar el Intent: aquí solo se filtra QUÉ se puede abrir
 * ([OpenWithRules]); quien pregunta al usuario antes de abrirlo es Dart.
 */
class OpenWith {
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null

    /** Lo que Dart aún no ha recogido; se entrega una sola vez. */
    private var pending: Map<String, String?>? = null

    /** Dart ya preguntó: lo que se resuelva después hay que mandárselo. */
    private var taken = false

    /** [launch] es el Intent que abrió la app, o null si el sistema lo repite. */
    fun attach(context: Context, engine: FlutterEngine, launch: Intent?) {
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "take" -> {
                        taken = true
                        result.success(pending)
                        pending = null
                    }
                    "read" -> read(context, call.arguments as? String, result)
                    else -> result.notImplemented()
                }
            }
        }
        receive(context, launch)
    }

    fun onNewIntent(context: Context, intent: Intent) = receive(context, intent)

    /** En otro hilo: el proveedor es de otra app y puede tardar lo que quiera. */
    private fun receive(context: Context, intent: Intent?) {
        if (intent?.action != Intent.ACTION_VIEW) return
        val data = intent.data ?: return
        if (data.scheme !in SCHEMES) return
        val mime = intent.type
        thread(name = "abrir-con") {
            val uri = try {
                safe(context, data)
            } catch (_: Exception) {
                null
            }
            if (uri == null) {
                Log.w(TAG, "rechazado: ${data.scheme}")
                return@thread
            }
            val request = mapOf(
                "uri" to uri.toString(),
                "mime" to mime,
                "name" to nameOf(context, uri),
            )
            main.post { deliver(request) }
        }
    }

    private fun deliver(request: Map<String, String?>) {
        val channel = channel
        if (channel == null || !taken) {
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

    /** [uri] si se puede abrir (un archivo, ya con su ruta real), o null. */
    private fun safe(context: Context, uri: Uri): Uri? = when (uri.scheme) {
        "http", "https" -> uri
        "content" -> {
            val authority = OpenWithRules.authority(uri.authority)
            val owner = authority?.let {
                context.packageManager.resolveContentProvider(it, 0)?.packageName
            }
            uri.takeIf {
                owner != context.packageName &&
                    OpenWithRules.foreignAuthority(authority, context.packageName)
            }
        }
        "file" -> uri.path?.let { File(it).canonicalFile }
            ?.takeIf {
                OpenWithRules.sharedFile(it.path, context.packageName, ownDirs(context)) &&
                    it.isFile
            }
            ?.let { Uri.fromFile(it) }
        else -> null
    }

    /** Todas las carpetas de Rensi, con su ruta real: interna, cifrada de
     * arranque, y las de cada volumen externo. */
    private fun ownDirs(context: Context): List<String> {
        val info = context.applicationInfo
        val external = context.getExternalFilesDirs(null).toList() +
            context.externalCacheDirs + context.obbDirs + context.externalMediaDirs
        return (listOf(File(info.dataDir), File(info.deviceProtectedDataDir),
            context.filesDir, context.cacheDir, context.codeCacheDir, context.noBackupFilesDir) +
            external)
            .filterNotNull() // un volumen sin montar viene como null
            .map { it.canonicalPath }
    }

    private fun nameOf(context: Context, uri: Uri): String? {
        if (uri.scheme == "content") {
            try {
                context.contentResolver
                    .query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { if (it.moveToFirst()) return it.getString(0) }
            } catch (_: Exception) {
                // Un proveedor ajeno puede fallar de cualquier manera.
            }
        }
        return uri.lastPathSegment
    }

    private fun read(context: Context, uri: String?, result: MethodChannel.Result) {
        thread(name = "abrir-con") {
            val bytes = try {
                // Otra vez: entre el aviso y el «sí» del usuario pudo cambiar.
                val source = uri?.let { safe(context, Uri.parse(it)) }
                    ?.takeIf { it.scheme == "content" || it.scheme == "file" }
                source?.let { context.contentResolver.openInputStream(it) }?.use { input ->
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
        const val TAG = "RensiAbrirCon"
        const val CHANNEL = "info.breisner.rensi.iptv/openwith"
        const val MAX_BYTES = 64 * 1024 * 1024
        val SCHEMES = setOf("content", "file", "http", "https")
    }
}

/** Qué puede abrirse desde otra app. Sin Android, para poder probarlo. */
internal object OpenWithRules {
    /** Los `file://` útiles viven en el almacenamiento compartido o en un USB. */
    private val SHARED = listOf("/storage/", "/mnt/")

    /** Almacenamiento adoptado: ahí Android guarda datos privados de las apps.
     * Su parte compartida se ve en `/storage/emulated`. */
    private const val ADOPTED = "/mnt/expand/"

    /** [path] y [own], las carpetas de la app, son canónicas: sin `..` ni
     * enlaces simbólicos. */
    fun sharedFile(path: String, app: String, own: List<String>): Boolean {
        // El almacenamiento compartido no distingue mayúsculas.
        val lower = path.lowercase() + "/"
        if (SHARED.none { path.startsWith(it) } || lower.startsWith(ADOPTED)) return false
        if (own.any { lower.startsWith(it.lowercase().trimEnd('/') + "/") }) return false
        return listOf("data", "obb", "media").none { "/android/$it/${app.lowercase()}/" in lower }
    }

    /** La autoridad sin el usuario de Android (`10@media`). */
    fun authority(raw: String?): String? =
        raw?.substringAfterLast('@')?.takeIf { it.isNotEmpty() }

    /** Los proveedores de Rensi dan acceso a sus propios archivos privados. */
    fun foreignAuthority(authority: String?, app: String): Boolean {
        val name = authority?.lowercase() ?: return false
        val own = app.lowercase()
        return name != own && !name.startsWith("$own.")
    }
}
