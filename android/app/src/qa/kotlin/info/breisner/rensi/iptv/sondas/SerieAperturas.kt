package info.breisner.rensi.iptv.sondas

import android.content.Intent
import android.graphics.Rect
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.view.SurfaceView
import info.breisner.rensi.iptv.videoplane.Baliza
import info.breisner.rensi.iptv.videoplane.muestraDe
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/** Lo que la serie necesita de cada sonda. Se llama en el hilo principal. */
interface Reproductor {
    /** [listo] cuando el motor aceptó la apertura (no cuando hay imagen). */
    fun abre(url: String, inicioMs: Long, listo: () -> Unit)

    /** [listo] cuando el motor quedó cerrado. */
    fun cierra(listo: () -> Unit)

    /** Posición en ms; se llama desde el hilo de la serie. */
    fun posicionMs(): Long?
}

/**
 * S4d · N aperturas seguidas SIN matar el proceso, alternando `url` y `url2`.
 *
 * Extras: `aperturas` (N), `url2`, `inicio2_ms`, `apertura_ms` (20000),
 * `entre_ms` (2000), `copia_ms` (1000; cada cuánto se lee el fotograma).
 *
 * S4e es lo mismo con aperturas largas: `BLOQUEO` sale si la imagen deja de
 * avanzar 8 s y la serie acaba ahí, porque ese proceso ya no se recupera.
 *
 * La dirige un hilo propio: si el hilo principal se bloquea,
 * la serie lo cuenta y escribe su pila en vez de colgarse con él.
 */
class SerieAperturas(
    private val intento: Intent,
    private val reproductor: Reproductor,
    private val superficie: () -> SurfaceView?,
    private val region: Rect? = null,
) {
    private val principal = Handler(Looper.getMainLooper())
    private val copias = HandlerThread("sonda-copias").apply { start() }

    @Volatile private var viva = true

    fun empieza() = thread(name = "sonda-serie") {
        val n = intento.getIntExtra("aperturas", 6)
        val dura = intento.getIntExtra("apertura_ms", 20_000).toLong()
        val entre = intento.getIntExtra("entre_ms", 2_000).toLong()
        val clips = listOfNotNull(
            intento.getStringExtra("url")?.let { it to intento.getLongExtra("inicio_ms", 0) },
            intento.getStringExtra("url2")?.let { it to intento.getLongExtra("inicio2_ms", 0) },
        )
        var bien = 0
        var hechas = 0
        reproducidoMs = 0
        for (i in 1..n) {
            if (!viva) break
            val clip = (i - 1) % clips.size
            hechas++
            if (apertura(i, n, clip + 1, clips[clip], dura)) bien++
            if (congelado) break
            if (!cierra(i)) break
            SystemClock.sleep(entre)
        }
        Baliza.emite("SERIE_FIN", "reproducido_ms" to reproducidoMs, "bien" to bien, "mal" to hechas - bien, "sin_hacer" to n - hechas)
        copias.quitSafely()
    }

    private var congelado = false
    private var reproducidoMs = 0L

    fun para() {
        viva = false
    }

    private fun apertura(i: Int, n: Int, clip: Int, que: Pair<String, Long>, dura: Long): Boolean {
        Baliza.emite("APERTURA", "n" to i, "de" to n, "clip" to clip)
        val t0 = SystemClock.uptimeMillis()
        var aceptadaMs = -1L
        principal.post {
            reproductor.abre(que.first, que.second) { aceptadaMs = SystemClock.uptimeMillis() - t0 }
        }
        val huellas = LinkedHashSet<String>()
        var legibles = 0
        var imagenMs = -1L
        var primera: Long? = null
        var ultima: Long? = null
        var bloqueo = false
        val cadaCopia = intento.getIntExtra("copia_ms", 1000).toLong()
        var proximaCopia = cadaCopia
        var avanzoEn = t0
        while (viva && SystemClock.uptimeMillis() - t0 < dura) {
            SystemClock.sleep(1000)
            if (!bloqueo) bloqueo = bloqueado(i)
            val ahora = reproductor.posicionMs()
            val t = SystemClock.uptimeMillis()
            if (ahora != null && ahora != ultima) {
                // A menos de 3 s de la lectura anterior: tiempo reproducido de verdad.
                if (ultima != null && t - avanzoEn < 3000) reproducidoMs += t - avanzoEn
                avanzoEn = t
                if (primera == null) primera = ahora
                ultima = ahora
            } else if ((ultima ?: 0) > (primera ?: 0) && t - avanzoEn >= 8000) {
                congelado = true
                Baliza.emite(
                    "BLOQUEO", "n" to i, "clip" to clip, "a_ms" to avanzoEn - t0, "pos_ms" to ultima,
                    "mpv_contesta" to (ahora != null), "reproducido_ms" to reproducidoMs,
                )
                break
            }
            if (t - t0 < proximaCopia) continue
            proximaCopia += cadaCopia
            val huella = copia() ?: continue
            legibles++
            // La primera huella puede ser el último fotograma de la apertura
            // anterior, que se queda en la superficie: imagen nueva y viva = 3.
            if (huellas.add(huella) && huellas.size == 3) imagenMs = SystemClock.uptimeMillis() - t0
        }
        val avance = (ultima ?: 0) - (primera ?: 0)
        // Si este aparato no deja leer la superficie solo queda la posición, que
        // también avanza con sonido y pantalla negra: `base` dice cuál se usó.
        val porHuella = legibles >= 4
        val bien = !bloqueo && !congelado && if (porHuella) huellas.size >= 3 else avance >= 3000
        Baliza.emite(
            "APERTURA_RESULTADO", "n" to i, "clip" to clip, "ok" to bien,
            "base" to if (porHuella) "huella" else "posicion", "huellas" to huellas.size,
            "imagen_ms" to imagenMs, "aceptada_ms" to aceptadaMs, "avance_ms" to avance, "bloqueo" to bloqueo,
        )
        return bien
    }

    private fun cierra(i: Int): Boolean {
        val t0 = SystemClock.uptimeMillis()
        val fin = CountDownLatch(1)
        principal.post { reproductor.cierra(fin::countDown) }
        val cerrado = fin.await(12, TimeUnit.SECONDS)
        if (cerrado) {
            Baliza.emite("CERRADO", "n" to i, "ms" to SystemClock.uptimeMillis() - t0)
        } else {
            Baliza.emite("CIERRE_COLGADO", "n" to i)
            pila()
        }
        return cerrado
    }

    /** ¿Tarda el hilo principal más de 4 s en atender algo? */
    private fun bloqueado(i: Int): Boolean {
        val eco = CountDownLatch(1)
        principal.post(eco::countDown)
        if (eco.await(4, TimeUnit.SECONDS)) return false
        Baliza.emite("HILO_PRINCIPAL_BLOQUEADO", "n" to i)
        pila()
        return true
    }

    private fun pila() = Looper.getMainLooper().thread.stackTrace.take(25).forEachIndexed { k, e ->
        Baliza.emite("PILA", "k" to k, "en" to e)
    }

    private fun copia(): String? {
        val de = superficie() ?: return null
        val fin = CountDownLatch(1)
        var salida: String? = null
        muestraDe(de, region, Handler(copias.looper)) { codigo, _, huella ->
            if (codigo == 0) salida = huella
            fin.countDown()
        }
        fin.await(2, TimeUnit.SECONDS)
        return salida
    }

    companion object {
        fun pedida(intento: Intent) = intento.getIntExtra("aperturas", 1) > 1
    }
}
