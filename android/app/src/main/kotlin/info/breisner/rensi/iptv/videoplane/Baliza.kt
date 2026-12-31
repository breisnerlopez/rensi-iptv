package info.breisner.rensi.iptv.videoplane

import android.util.Log

/**
 * Líneas de registro con formato fijo: `EVENTO clave=valor clave=valor`.
 * Las sondas QA cambian la etiqueta a `RENSI_SONDA`.
 *
 * Nunca se escribe una URL: en las listas Xtream lleva usuario y contraseña.
 */
object Baliza {
    @Volatile var etiqueta = "RENSI_PLANO"
    @Volatile var sonda = ""

    private val url = Regex("""[a-zA-Z][a-zA-Z0-9+.-]*://\S+""")

    fun limpia(texto: String): String =
        texto.replace(url, "<url>").replace('\n', ' ').trim().take(300)

    fun emite(evento: String, vararg datos: Pair<String, Any?>) {
        val prefijo = if (sonda.isEmpty()) "" else "sonda=$sonda "
        val cuerpo = datos.joinToString(" ") { (k, v) -> "$k=${limpia(v.toString())}" }
        Log.i(etiqueta, "$evento $prefijo$cuerpo".trim())
    }
}
