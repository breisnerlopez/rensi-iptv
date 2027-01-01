package info.breisner.rensi.iptv

/**
 * El dictado en curso en la pantalla de Google, común a todas las MainActivity
 * del proceso: si Google contesta con un Intent de búsqueda y no con un
 * resultado, puede recibirlo otra instancia, abierta encima. [R] es a quien se
 * contesta. Solo desde el hilo principal.
 */
class OverlayDictation<R : Any> {
    /** [close] quita la pantalla de Google; recibe quién se queda con el dictado. */
    class Pending<R>(val owner: Any, val result: R, val close: (by: Any) -> Unit)

    private var current: Pending<R>? = null

    /** False si ya hay uno en curso. */
    fun begin(owner: Any, result: R, close: (by: Any) -> Unit): Boolean {
        if (current != null) return false
        current = Pending(owner, result, close)
        return true
    }

    /** El de [owner], una sola vez. */
    fun take(owner: Any): R? {
        val held = current?.takeIf { it.owner === owner } ?: return null
        current = null
        return held.result
    }

    /** El que haya, lo abriera quien lo abriera, una sola vez. */
    fun claim(): Pending<R>? = current.also { current = null }

    private var answer: String? = null
    private var answeredAt = 0L

    /** Apunta el texto con que se contestó un dictado; [now] en milisegundos. */
    fun answered(text: String, now: Long) {
        answer = normalized(text)
        answeredAt = now
    }

    /**
     * True si [text] es el mismo dictado que se acaba de contestar, llegado por
     * la otra vía (Google manda a veces resultado y búsqueda): no se busca dos
     * veces. Una sola vez, y solo durante [ECHO_WINDOW_MS].
     */
    fun echoes(text: String, now: Long): Boolean {
        val last = answer ?: return false
        answer = null
        return now - answeredAt in 0..ECHO_WINDOW_MS && last == normalized(text)
    }

    private fun normalized(text: String) = text.trim().lowercase()

    companion object {
        const val ECHO_WINDOW_MS = 5_000L

        /** Clave con la que la actividad que recogió un dictado lo recuerda al recrearse. */
        const val STATE_TOOK_OVER = "rensi.tookOverDictation"

        /**
         * Si una MainActivity recién creada debe repetir a Android que Dart
         * atiende ATRÁS: la que recogió un dictado ([tookOver]) o su recreación
         * por el sistema ([restoredTookOver]); Dart, en el motor compartido, no
         * lo repite.
         */
        fun repeatsBack(tookOver: Boolean, restoredTookOver: Boolean, dartHandlesBack: Boolean) =
            dartHandlesBack && (tookOver || restoredTookOver)
    }
}
