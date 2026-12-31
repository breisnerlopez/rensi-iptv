package info.breisner.rensi.iptv.sondas

import io.flutter.embedding.engine.renderer.FlutterRenderer

/**
 * Imágenes de vídeo que la textura de Flutter tiene sin devolver al decodificador:
 * `en_cola` (recibidas y sin pintar) y `retenidas` (ya pintadas, que solo suelta
 * al llegar otra). No hay API pública: se lee por reflexión y solo sirve con la
 * versión de Flutter del proyecto. `proguard-qa.pro` conserva los nombres.
 */
internal fun imagenesRetenidas(pintor: FlutterRenderer): Map<String, Any?> = try {
    val campo = FlutterRenderer::class.java.getDeclaredField("imageReaderProducers")
    campo.isAccessible = true
    var cola = 0
    var retenidas = 0
    for (p in campo.get(pintor) as List<*>) {
        fun cuenta(n: String) = p!!.javaClass.getMethod(n).apply { isAccessible = true }.invoke(p) as Int
        cola += cuenta("numImages")
        retenidas += cuenta("pendingDequeuedImages")
    }
    mapOf("tex_en_cola" to cola, "tex_retenidas" to retenidas)
} catch (e: ReflectiveOperationException) {
    mapOf("tex_error" to e.javaClass.simpleName)
}
