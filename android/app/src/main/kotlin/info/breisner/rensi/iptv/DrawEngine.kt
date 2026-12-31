package info.breisner.rensi.iptv

import android.content.Context
import android.util.Log
import info.breisner.rensi.iptv.videoplane.MediaTekTv
import io.flutter.FlutterInjector

/**
 * Motor de dibujo de Flutter: Skia en las TV MediaTek, el de fábrica (Impeller) en
 * lo demás.
 *
 * En esas TV, con Impeller sobre Vulkan, a veces faltan letras hasta cerrar la app:
 * el motor da por dibujado un glifo aunque el envío a la GPU se haya perdido, y no
 * lo repite. Se vio al cargar una lista. Quitar esto cuando Flutter lo arregle; las
 * versiones que ya no traen Skia ignoran la opción.
 */
internal object DrawEngine {
    private const val TAG = "RENSI_NATIVE"

    /** `true` = Skia. [forced] solo existe en la app QA (preferencia `qa_motor`). */
    fun usesSkia(forced: Any?, television: Boolean, mediaTek: () -> Boolean): Boolean =
        when (forced) {
            "skia" -> true
            "impeller" -> false
            else -> television && mediaTek()
        }

    /**
     * Antes de crear el motor. El argumento habitual (`getFlutterShellArgs`) no llega:
     * el motor lo crea audio_service. La primera inicialización del proceso manda.
     */
    fun prepare(context: Context) {
        try {
            val forced = if (context.packageName.endsWith(".qa")) {
                context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                    .all["flutter.qa_motor"]
            } else {
                null
            }
            val skia = usesSkia(forced, TvDevice.isTelevision(context)) { MediaTekTv.esta }
            Log.i(TAG, "motor=${if (skia) "skia" else "fabrica"} forzado=${forced ?: "no"}")
            if (!skia) return
            val app = context.applicationContext
            FlutterInjector.instance().flutterLoader().apply {
                startInitialization(app)
                ensureInitializationComplete(app, arrayOf("--enable-impeller=false"))
            }
        } catch (e: Exception) {
            // Se sigue con el motor de fábrica.
            Log.w(TAG, "motor=? ${e.javaClass.simpleName}")
        }
    }
}
