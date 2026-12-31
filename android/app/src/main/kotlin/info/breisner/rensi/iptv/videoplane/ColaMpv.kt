package info.breisner.rensi.iptv.videoplane

import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/**
 * Hilo único por el que pasan todas las llamadas del plano a mpv. Hay una sola
 * cola en el proceso y nunca se apaga: así, «cerrar» de un reproductor viejo
 * espera de verdad a lo que quede de él aunque la actividad ya sea otra.
 */
internal class ColaMpv(private val limiteMs: Long = LIMITE_MS) {
    private val hilo = Executors.newSingleThreadExecutor {
        Thread(it, "rensi-plano").apply { isDaemon = true }
    }

    /** Una espera venció y la cola no ha vuelto a avanzar desde entonces. */
    @Volatile var atascada = false
        private set

    fun encola(tarea: () -> Unit): Future<*> = hilo.submit {
        try {
            tarea()
        } finally {
            atascada = false
        }
    }

    /**
     * Espera a [tarea] como mucho [limiteMs]. Con la cola atascada no espera: una
     * salida a INICIO encadena varias esperas en el hilo principal y sumadas
     * pasarían de los 5 s con los que Android declara la app bloqueada.
     */
    fun espera(tarea: Future<*>): Boolean {
        if (tarea.isDone) return true
        if (atascada) return false
        return try {
            tarea.get(limiteMs, TimeUnit.MILLISECONDS)
            true
        } catch (_: TimeoutException) {
            atascada = true
            // Pudo terminar justo entre el vencimiento y la línea anterior.
            if (tarea.isDone) atascada = false
            false
        }
    }

    companion object {
        const val LIMITE_MS = 2500L
        val unica by lazy { ColaMpv() }
    }
}
