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
}
