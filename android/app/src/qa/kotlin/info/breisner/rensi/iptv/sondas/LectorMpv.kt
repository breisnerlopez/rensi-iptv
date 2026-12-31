package info.breisner.rensi.iptv.sondas

import info.breisner.rensi.iptv.videoplane.Baliza
import info.breisner.rensi.iptv.videoplane.MpvNativo
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/**
 * Lee propiedades de mpv en un hilo propio. Nunca en el principal: con salida
 * directa mpv puede estar esperando a que ese hilo libere un búfer, y la sonda
 * provocaría el bloqueo que intenta medir.
 */
class LectorMpv {
    private val hilo = Executors.newSingleThreadExecutor { Thread(it, "sonda-lector") }

    @Volatile private var handle = 0L

    // Primer LATIDO de esta apertura. `estimated-frame-number` es posición × fps
    // (empezando en el minuto 10 ya vale 14 400): solo la diferencia dice algo.
    private var inicial: Triple<Long, Long, Long>? = null

    fun usa(nuevo: Long) {
        inicial = null
        handle = nuevo
    }

    /**
     * Al volver no queda ninguna lectura en curso y el handle ya se puede
     * destruir. `false` si mpv no contesta: entonces NO se debe destruir aún.
     */
    fun suelta(): Boolean {
        handle = 0L
        return try {
            hilo.submit {}.get(3, TimeUnit.SECONDS)
            true
        } catch (_: TimeoutException) {
            Baliza.emite("MPV_NO_RESPONDE", "al" to "soltar")
            false
        }
    }

    fun lee(vararg nombres: String): Map<String, String>? {
        val tarea = hilo.submit(Callable {
            // Se mira en cada lectura: `suelta` pudo llegar entre medias.
            nombres.associateWith { n -> handle.let { if (it == 0L) "" else MpvNativo.texto(it, n) } }
        })
        return try {
            tarea.get(3, TimeUnit.SECONDS)
        } catch (_: TimeoutException) {
            Baliza.emite("MPV_NO_RESPONDE", "al" to nombres.first())
            null
        }
    }

    /** Escribe un LATIDO sin parar al que llama. */
    fun late(extra: Map<String, Any?> = emptyMap()) {
        if (handle == 0L) return
        hilo.execute {
            val h = handle
            if (h == 0L) return@execute
            fun t(n: String) = MpvNativo.texto(h, n)
            val ahora = Triple(
                t("frame-drop-count").toLongOrNull() ?: 0L,
                t("decoder-frame-drop-count").toLongOrNull() ?: 0L,
                t("estimated-frame-number").toLongOrNull() ?: 0L,
            )
            val base = inicial ?: ahora.also { inicial = it }
            Baliza.emite(
                "LATIDO", "pos" to t("time-pos"), "pausa" to t("pause"), "vid" to t("vid"),
                "hwdec" to t("hwdec-current"), "vo" to t("current-vo"),
                "perdidos_vo" to ahora.first, "perdidos_dec" to ahora.second, "fotograma" to ahora.third,
                "d_perdidos" to ahora.first - base.first + ahora.second - base.second,
                "d_fotogramas" to ahora.third - base.third, "avsync" to t("avsync"),
                // Descartan la red y miden el pico: segundos en memoria y bits por segundo.
                "cache_s" to t("demuxer-cache-duration"), "bitrate" to t("video-bitrate"),
                *extra.map { it.key to it.value }.toTypedArray(),
            )
        }
    }
}
