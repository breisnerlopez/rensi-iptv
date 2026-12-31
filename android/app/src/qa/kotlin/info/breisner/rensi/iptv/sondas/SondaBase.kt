package info.breisner.rensi.iptv.sondas

import android.app.Activity
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.View
import info.breisner.rensi.iptv.videoplane.Baliza
import info.breisner.rensi.iptv.videoplane.VideoPlaneView

/** Lo común a las sondas: etiqueta, latido periódico y huella del fotograma. */
class SondaBase(private val actividad: Activity, sonda: String, private val vista: VideoPlaneView?) {
    private val reloj = Handler(Looper.getMainLooper())
    private var latido: Runnable? = null
    private var ultima = ""

    init {
        Baliza.etiqueta = "RENSI_SONDA"
        Baliza.sonda = sonda
        val m = actividad.windowManager.defaultDisplay.mode
        Baliza.emite(
            "INICIO", "pid" to android.os.Process.myPid(), "api" to Build.VERSION.SDK_INT,
            "abi" to Build.SUPPORTED_ABIS.first(),
            "pantalla" to "${m.physicalWidth}x${m.physicalHeight}@${m.refreshRate}",
        )
        @Suppress("DEPRECATION")
        actividad.window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or
            View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
    }

    fun url(): String? = actividad.intent.getStringExtra("url").also {
        if (it.isNullOrEmpty()) Baliza.emite("ERROR", "que" to "falta el extra url")
    }

    fun late(cada: () -> Unit) {
        val periodo = actividad.intent.getIntExtra("latido_ms", 5000).toLong()
        if (periodo <= 0) return
        latido = object : Runnable {
            override fun run() {
                cada()
                if (actividad.intent.getBooleanExtra("muestra", true)) muestra()
                reloj.postDelayed(this, periodo)
            }
        }.also { reloj.postDelayed(it, periodo) }
    }

    private fun muestra() {
        vista?.muestra { codigo, luma, huella ->
            Baliza.emite(
                "MUESTRA", "codigo" to codigo, "luma" to luma, "huella" to huella,
                "cambia" to (huella != ultima),
            )
            ultima = huella
        }
    }

    fun para() {
        latido?.let(reloj::removeCallbacks)
        latido = null
    }
}
