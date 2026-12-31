package info.breisner.rensi.iptv.sondas

import android.app.Activity
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.View
import info.breisner.rensi.iptv.videoplane.Baliza
import info.breisner.rensi.iptv.videoplane.VideoPlaneView

/** Lo común a las sondas: etiqueta, latido periódico y huella del fotograma. */
class SondaBase(private val actividad: Activity, sonda: String, private val vista: VideoPlaneView?) {
    private val reloj = Handler(Looper.getMainLooper())
    private val enMarcha = mutableListOf<Runnable>()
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

    /** Las sondas van mudas salvo `--ez sonido true`: se lanzan en casa de alguien. */
    val muda get() = !actividad.intent.getBooleanExtra("sonido", false)

    /** Extra `mpv`: `opcion=valor;opcion=valor`, para comparar variantes. */
    val opcionesMpv: Map<String, String>
        get() = actividad.intent.getStringExtra("mpv").orEmpty().split(';')
            .filter { '=' in it }.associate { it.substringBefore('=') to it.substringAfter('=') }

    /**
     * Extras: `latido_ms` (5000; 0 = nunca) y `muestra_ms` (como el latido).
     * La muestra se puede apagar aparte (`--ez muestra false`): copiar un
     * fotograma 4K ocupa la GPU y el hilo principal más de medio segundo.
     */
    fun late(cada: () -> Unit) {
        val latido = actividad.intent.getIntExtra("latido_ms", 5000)
        repite(latido, cada)
        if (actividad.intent.getBooleanExtra("muestra", true)) {
            repite(actividad.intent.getIntExtra("muestra_ms", latido), ::muestra)
        }
    }

    private fun repite(ms: Int, tarea: () -> Unit) {
        if (ms <= 0) return
        enMarcha += object : Runnable {
            override fun run() {
                tarea()
                reloj.postDelayed(this, ms.toLong())
            }
        }.also { reloj.postDelayed(it, ms.toLong()) }
    }

    private fun muestra() {
        val t0 = SystemClock.uptimeMillis()
        vista?.muestra { codigo, luma, huella ->
            Baliza.emite(
                "MUESTRA", "codigo" to codigo, "luma" to luma, "huella" to huella,
                "cambia" to (huella != ultima),
                "ms" to SystemClock.uptimeMillis() - t0,
            )
            ultima = huella
        }
    }

    fun para() {
        enMarcha.forEach(reloj::removeCallbacks)
        enMarcha.clear()
    }
}
