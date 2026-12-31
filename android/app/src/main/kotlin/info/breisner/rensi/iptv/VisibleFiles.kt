package info.breisner.rensi.iptv

import android.content.Context
import android.content.Intent
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Qué puede hacer este aparato con los archivos que no son de Rensi: la versión
 * de Android, que decide el permiso, y si hay un selector de documentos.
 */
object VisibleFiles {
    private const val CHANNEL = "info.breisner.rensi.iptv/files"

    fun attach(context: Context, engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "info" -> result.success(
                        mapOf(
                            "sdk" to Build.VERSION.SDK_INT,
                            "picker" to hasPicker(context),
                        ),
                    )
                    else -> result.notImplemented()
                }
            }
    }

    private fun hasPicker(context: Context): Boolean {
        val open = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
        return try {
            VisibleFilesRules.realPicker(open.resolveActivity(context.packageManager)?.packageName)
        } catch (_: Exception) {
            false
        }
    }
}

/** Sin Android, para poder probarlo. */
internal object VisibleFilesRules {
    /**
     * Google TV no trae selector, pero sí un paquete de relleno que responde en
     * su lugar y solo enseña «no hay ninguna app que pueda hacer esto».
     */
    fun realPicker(owner: String?): Boolean =
        owner != null && !owner.contains("frameworkpackagestubs")
}
