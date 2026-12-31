package info.breisner.rensi.iptv

import android.app.Activity
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.SurfaceHolder
import android.view.View
import android.view.ViewGroup
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterSurfaceView

/** Motor de dibujo de Flutter: cuál se usa y cómo se le hace empezar de cero. */
internal object DrawEngine {
    private const val TAG = "RENSI_NATIVE"

    /**
     * Antes de crear el motor. Solo en la app QA: la preferencia `qa_motor=skia` deja
     * de usar Impeller. El argumento habitual (`getFlutterShellArgs`) no llega, porque
     * el motor lo crea audio_service; la primera inicialización del proceso manda.
     */
    fun prepare(context: Context) {
        if (!context.packageName.endsWith(".qa")) return
        try {
            val skia = context
                .getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .all["flutter.qa_motor"] == "skia"
            Log.i(TAG, "motor=${if (skia) "skia" else "fabrica"}")
            if (!skia) return
            val app = context.applicationContext
            FlutterInjector.instance().flutterLoader().apply {
                startInitialization(app)
                ensureInitializationComplete(app, arrayOf("--enable-impeller=false"))
            }
        } catch (e: Exception) {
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
