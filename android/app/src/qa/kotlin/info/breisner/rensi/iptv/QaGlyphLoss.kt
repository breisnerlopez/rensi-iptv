package info.breisner.rensi.iptv

import android.content.Context
import android.util.Log

/**
 * Hace que Flutter pierda letras de verdad, para probar el remedio (`rensi_qa_glyphs.c`).
 * Solo si está la preferencia `qa_letras_perder`: ms de copias perdidas al arrancar, o 0
 * para dejarlo listo y perderlas después con `glyphs-lose`.
 */
internal object QaGlyphLoss {
    private var ready = false

    fun install(context: Context) {
        val boot = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .all["flutter.qa_letras_perder"] as? Number ?: return
        try {
            System.loadLibrary("flutter")
            System.loadLibrary("rensi_qa_glyphs")
            ready = hook(boot.toInt())
        } catch (e: UnsatisfiedLinkError) {
            Log.w("RENSI_QA_LETRAS", "sin enganche: ${e.message}")
        }
    }

    fun lose(ms: Int): Boolean {
        if (ready) arm(ms)
        return ready
    }

    fun report(): Map<String, Any>? = if (!ready) null else counts().let {
        mapOf("seen" to it[0], "lost" to it[1], "vulkan" to (it[2] == 1))
    }

    private external fun hook(boot: Int): Boolean
    private external fun arm(ms: Int)
    private external fun counts(): IntArray
}
