package info.breisner.rensi.iptv.videoplane

import android.os.Handler
import android.os.Looper
import android.view.Surface
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/**
 * Une un reproductor mpv con una Surface y la suelta a tiempo.
 *
 * Todas las llamadas a mpv van en un único hilo de trabajo: así se conserva el
 * orden y el hilo principal puede poner un límite a la espera. La referencia
 * global a la Surface se borra solo cuando mpv ya la soltó, de modo que ni
 * siquiera un límite vencido deja a mpv con un objeto Java borrado (el SIGSEGV
 * del que avisa media_kit).
 */
internal class MpvPlaneBinding(private val aviso: (evento: String, datos: Map<String, Any>) -> Unit) {
    private val hilo = Executors.newSingleThreadExecutor { Thread(it, "rensi-plano") }
    private val principal = Handler(Looper.getMainLooper())

    // Solo se tocan desde el hilo principal.
    private var handle = 0L
    private var hwdec = "mediacodec"
    private var surface: Surface? = null

    // Solo se tocan desde [hilo].
    private var referencia = 0L
    private var manejado = 0L
    private var veces = 0

    fun asocia(nuevo: Long, decodificador: String) {
        if (handle != 0L && handle != nuevo) suelta("cambio_reproductor")
        handle = nuevo
        hwdec = decodificador
        engancha()
    }

    fun superficie(nueva: Surface) {
        surface = nueva
        engancha()
    }

    /** La Surface sigue viva pero la actividad vuelve de estar parada. */
    fun engancha() {
        val s = surface?.takeIf { it.isValid } ?: return
        val h = handle
        val decodificador = hwdec
        if (h == 0L) return
        hilo.execute {
            if (referencia != 0L) return@execute
            val t0 = System.nanoTime()
            val ref = MpvNativo.nuevaReferencia(s)
            // EL ORDEN IMPORTA: `wid` antes de `vo`, y `vid` al final para que el
            // decodificador se abra ya con la superficie puesta.
            MpvNativo.propiedad(h, "vo", "null")
            val a = MpvNativo.propiedad(h, "wid", ref.toString())
            MpvNativo.propiedad(h, "hwdec", decodificador)
            val b = MpvNativo.propiedad(h, "vo", "mediacodec_embed")
            val c = MpvNativo.propiedad(h, "vid", "auto")
            referencia = ref
            manejado = h
            veces++
            val ms = (System.nanoTime() - t0) / 1_000_000
            val n = veces
            Baliza.emite("ENGANCHADO", "vez" to n, "ms" to ms, "wid" to a, "vo" to b, "vid" to c)
            principal.post { aviso("enganchado", mapOf("vez" to n, "ok" to (a >= 0 && b >= 0))) }
        }
    }

    /** Bloquea hasta que mpv suelta la Surface, con límite. */
    fun suelta(motivo: String): Boolean {
        val tarea = hilo.submit {
            if (referencia == 0L) return@submit
            val t0 = System.nanoTime()
            if (MpvNativo.texto(manejado, "current-tracks/audio/id").isEmpty()) {
                // Sin audio, `vid=no` dejaría a mpv sin ninguna pista y daría el
                // título por terminado (visto, siguiente episodio…) al salir a
                // INICIO. Cambiar el `vo` ya cierra MediaCodec y rehace el
                // decodificador. `vo` ANTES que `hwdec`: al revés, un fotograma de
                // software llega a la salida vieja, mpv da la pista por mala y
                // también termina el archivo.
                MpvNativo.propiedad(manejado, "vo", "null")
                MpvNativo.propiedad(manejado, "hwdec", "no")
            } else {
                MpvNativo.propiedad(manejado, "vid", "no")
                MpvNativo.propiedad(manejado, "vo", "null")
            }
            MpvNativo.propiedad(manejado, "wid", "0")
            MpvNativo.borrarReferencia(referencia)
            referencia = 0L
            manejado = 0L
            Baliza.emite("SOLTADO", "motivo" to motivo, "ms" to (System.nanoTime() - t0) / 1_000_000)
            principal.post { aviso("soltado", mapOf("motivo" to motivo)) }
        }
        return try {
            tarea.get(LIMITE_MS, TimeUnit.MILLISECONDS)
            true
        } catch (_: TimeoutException) {
            Baliza.emite("ERROR", "que" to "mpv no soltó la superficie en ${LIMITE_MS}ms", "motivo" to motivo)
            false
        }
    }

    fun superficiePerdida() {
        surface = null
        suelta("superficie_destruida")
    }

    /** Fin del reproductor [cual]; después de esto su handle no se vuelve a usar. */
    fun desasocia(cual: Long) {
        if (cual != handle) return
        handle = 0L
        suelta("cierre")
    }

    fun cierra() {
        desasocia(handle)
        surface = null
        hilo.shutdown()
    }

    private companion object {
        // Por debajo de los 5 s con los que Android declara la app bloqueada.
        const val LIMITE_MS = 2500L
    }
}
