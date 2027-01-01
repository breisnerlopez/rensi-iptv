package info.breisner.rensi.iptv

import android.app.SearchManager
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Búsquedas que llegan de fuera de la app: «busca Dune en Rensi» al Asistente, o
 * un título elegido en la búsqueda global de Google TV.
 *
 * Todo viaja a Dart como `rensi://search?…`: con `q` abre Buscar con eso
 * escrito; con `p`, `t` e `id`, abre ese título. Lo que llega es un Intent que
 * puede mandar cualquier app: Dart lo valida y aplica el PIN.
 */
class AssistantSearch {
    private var channel: MethodChannel? = null

    /** Enlace que Dart aún no ha recogido; se entrega una sola vez. */
    private var pending: String? = null

    /** [launch] es el Intent que abrió la app, o null si el sistema lo repite. */
    fun attach(engine: FlutterEngine, launch: Intent?) {
        linkOf(launch)?.let { pending = it }
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                if (call.method == "take") {
                    result.success(pending)
                    pending = null
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    fun onNewIntent(intent: Intent) {
        linkOf(intent)?.let(::deliver)
    }

    /** Un dictado cuyo resultado llegó cuando ya nadie lo esperaba. */
    fun onOrphanDictation(text: String) = deliver(queryLink(text))

    private fun deliver(link: String) {
        val channel = channel
        if (channel == null) {
            pending = link
            return
        }
        channel.invokeMethod("open", link, object : MethodChannel.Result {
            override fun success(result: Any?) {}
            override fun error(code: String, message: String?, details: Any?) {}
            override fun notImplemented() {
                pending = link
            }
        })
    }

    /** Lo que pide buscar un Intent del Asistente, o null si es otra cosa. */
    fun queryOf(intent: Intent?): String? = when (intent?.action) {
        Intent.ACTION_SEARCH, ACTION_GMS_SEARCH ->
            intent.getStringExtra(SearchManager.QUERY)?.trim()?.takeIf { it.isNotEmpty() }
        else -> null
    }

    private fun linkOf(intent: Intent?): String? = when (intent?.action) {
        Intent.ACTION_SEARCH, ACTION_GMS_SEARCH -> queryOf(intent)?.let(::queryLink)
        Intent.ACTION_VIEW ->
            intent.data
                ?.takeIf { it.scheme == "rensi" && it.host == "search" }
                ?.toString()
        else -> null
    }

    private fun queryLink(text: String): String =
        Uri.Builder().scheme("rensi").authority("search")
            .appendQueryParameter("q", text.take(200)).build().toString()

    private companion object {
        const val CHANNEL = "info.breisner.rensi.iptv/search"
        const val ACTION_GMS_SEARCH = "com.google.android.gms.actions.SEARCH_ACTION"
    }
}
