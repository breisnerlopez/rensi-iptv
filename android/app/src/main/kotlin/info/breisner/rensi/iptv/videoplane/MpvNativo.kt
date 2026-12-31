package info.breisner.rensi.iptv.videoplane

import android.view.Surface

/**
 * Acceso directo a la libmpv que trae media_kit, sin pasar por Dart.
 * Ver `src/main/cpp/rensi_mpv.c`. [handle] es el `mpv_handle*` del reproductor
 * (`await player.handle` en Dart).
 */
internal object MpvNativo {
    private val cargada: Boolean = try {
        System.loadLibrary("rensi_mpv")
        true
    } catch (_: UnsatisfiedLinkError) {
        false
    }

    /** `false` si falta alguna de las dos bibliotecas: entonces no hay plano. */
    val utilizable: Boolean by lazy { cargada && disponible() }

    private external fun disponible(): Boolean

    external fun nuevaReferencia(surface: Surface): Long
    external fun borrarReferencia(ref: Long)
    external fun propiedad(handle: Long, nombre: String, valor: String): Int
    external fun registro(handle: Long, nivel: String): Int
    external fun leer(handle: Long, nombre: String): ByteArray?

    fun texto(handle: Long, nombre: String): String =
        leer(handle, nombre)?.toString(Charsets.UTF_8) ?: ""

    // Reproductor completo sin Dart: solo lo usa la sonda S4a.
    external fun crear(): Long
    external fun opcion(handle: Long, nombre: String, valor: String): Int
    external fun inicializar(handle: Long): Int
    external fun observar(handle: Long, nombre: String): Int
    external fun orden(handle: Long, args: Array<String>): Int
    external fun esperar(handle: Long, segundos: Double): ByteArray?
    external fun destruir(handle: Long)
}
