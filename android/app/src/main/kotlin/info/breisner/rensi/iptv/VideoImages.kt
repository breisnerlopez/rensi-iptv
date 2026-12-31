package info.breisner.rensi.iptv

import android.media.Image
import io.flutter.embedding.engine.renderer.FlutterRenderer

/**
 * Imágenes de vídeo que Flutter retiene sin devolverlas al decodificador.
 *
 * `ImageReaderSurfaceProducer` guarda las 3 últimas dibujadas, y hasta 2 más en
 * cola, y solo las suelta cuando llega OTRA. Si el decodificador se queda sin
 * búferes por eso, no puede producirla: ninguno de los dos avanza, y mpv espera
 * dentro del decodificador sin límite. Flutter no ofrece forma de devolverlas, de
 * ahí la reflexión (nombres conservados en proguard-rules.pro).
 */
object VideoImages {
    /** `[en cola, dibujadas]` de todas las texturas y, si [free], cuántas se soltaron. */
    fun inspect(renderer: FlutterRenderer, free: Boolean): Map<String, Int> {
        var queued = 0
        var drawn = 0
        var freed = 0
        val producers = field(renderer, "imageReaderProducers") as List<*>
        for (producer in producers.filterNotNull()) {
            synchronized(field(producer, "lock")!!) {
                @Suppress("UNCHECKED_CAST")
                val last = field(producer, "lastDequeuedImage") as MutableList<Any>
                val queues = (field(producer, "imageReaderQueue") as Collection<*>)
                    .map {
                        @Suppress("UNCHECKED_CAST")
                        field(it!!, "imageQueue") as java.util.ArrayDeque<Any>
                    }
                drawn += last.size
                queued += queues.sumOf { it.size }
                if (free) {
                    // La última se queda: es la que está en pantalla.
                    while (last.size > 1) {
                        close(last.removeAt(0))
                        freed++
                    }
                    for (queue in queues) {
                        while (queue.isNotEmpty()) {
                            close(queue.removeFirst())
                            freed++
                        }
                    }
                }
            }
        }
        return mapOf("queued" to queued, "drawn" to drawn, "freed" to freed)
    }

    private fun close(perImage: Any) = (field(perImage, "image") as Image).close()

    private fun field(owner: Any, name: String): Any? =
        owner.javaClass.getDeclaredField(name).apply { isAccessible = true }.get(owner)
}
