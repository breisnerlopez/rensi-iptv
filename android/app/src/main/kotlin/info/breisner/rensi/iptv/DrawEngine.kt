package info.breisner.rensi.iptv

import android.app.Activity
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.SurfaceHolder
import android.view.View
import android.view.ViewGroup
import info.breisner.rensi.iptv.videoplane.MediaTekTv
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterSurfaceView

/** Motor de dibujo de Flutter: cuál se usa y cómo se le hace empezar de cero. */
internal object DrawEngine {
    private const val TAG = "RENSI_NATIVE"

    /**
     * SIN DECIDIR: Skia en las TV MediaTek conocidas, donde a Impeller sobre Vulkan a
     * veces le faltan letras. La otra salida es `GlyphGuard.enabled` (glyph_guard.dart);
     * al elegir una, se borra la otra.
     */
    private const val SKIA_ON_MEDIATEK = false

    /** `true` = Skia. [forced] es la preferencia `qa_motor`; solo existe en la app QA. */
    fun usesSkia(
        forced: Any?,
        television: Boolean,
        byDefault: Boolean = SKIA_ON_MEDIATEK,
        mediaTek: () -> Boolean,
    ): Boolean = when (forced) {
        "skia" -> true
        "impeller" -> false
        "auto" -> television && mediaTek()
        else -> byDefault && television && mediaTek()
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
            Log.i(TAG, "motor=${if (skia) "skia" else "fabrica"}")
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

    /** Destruye y recrea la superficie de Flutter. Contesta si volvió a crearse. */
    fun refreshSurface(activity: Activity, done: (Boolean) -> Unit) {
        val view = find(activity.window.decorView) ?: return done(false)
        val main = Handler(Looper.getMainLooper())
        var answered = false
        val callback = object : SurfaceHolder.Callback {
            override fun surfaceCreated(holder: SurfaceHolder) = finish(true)
            override fun surfaceChanged(h: SurfaceHolder, f: Int, w: Int, a: Int) {}
            override fun surfaceDestroyed(holder: SurfaceHolder) {
                main.post { view.visibility = View.VISIBLE }
            }

            fun finish(ok: Boolean) {
                if (answered) return
                answered = true
                view.holder.removeCallback(this)
                view.visibility = View.VISIBLE
                main.post { done(ok) }
            }
        }
        view.holder.addCallback(callback)
        view.visibility = View.INVISIBLE
        main.postDelayed({ callback.finish(false) }, 2000)
    }

    private fun find(view: View): FlutterSurfaceView? {
        if (view is FlutterSurfaceView) return view
        if (view !is ViewGroup) return null
        for (i in 0 until view.childCount) find(view.getChildAt(i))?.let { return it }
        return null
    }
}
