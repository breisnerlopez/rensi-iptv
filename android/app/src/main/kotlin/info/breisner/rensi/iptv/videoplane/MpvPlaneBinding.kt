package info.breisner.rensi.iptv.videoplane

import android.os.Handler
import android.os.Looper
import android.view.Surface
import java.util.concurrent.Future

/** Lo que hace falta de mpv y de JNI; aparte para poder probar el orden sin Android. */
internal interface MotorPlano<S> {
    val salida: String get() = "mediacodec_embed"
    fun valida(superficie: S): Boolean
    fun nuevaReferencia(superficie: S): Long
    fun borrarReferencia(ref: Long)
    fun propiedad(handle: Long, nombre: String, valor: String): Int
    fun texto(handle: Long, nombre: String): String
    fun registro(handle: Long, nivel: String)
}

internal object MotorMpv : MotorPlano<Surface> {
    /** Solo la cambian las sondas QA, para probar `vo=gpu` sobre el plano. */
    @Volatile override var salida = "mediacodec_embed"
    override fun valida(superficie: Surface) = superficie.isValid
    override fun nuevaReferencia(superficie: Surface) = MpvNativo.nuevaReferencia(superficie)
    override fun borrarReferencia(ref: Long) = MpvNativo.borrarReferencia(ref)
    override fun propiedad(handle: Long, nombre: String, valor: String) = MpvNativo.propiedad(handle, nombre, valor)
    override fun texto(handle: Long, nombre: String) = MpvNativo.texto(handle, nombre)
    override fun registro(handle: Long, nivel: String) {
        MpvNativo.registro(handle, nivel)
    }
}

internal fun uneConMpv(aviso: (evento: String, datos: Map<String, Any>) -> Unit): MpvPlaneBinding<Surface> {
    val principal = Handler(Looper.getMainLooper())
    return MpvPlaneBinding(MotorMpv, ColaMpv.unica, { principal.post(it) }, { que, datos -> Baliza.emite(que, *datos) },
        { ms, tarea -> principal.postDelayed(tarea, ms) }, aviso)
}

/**
 * Une un reproductor mpv con una Surface y la suelta a tiempo.
 *
 * Todas las llamadas a mpv van en [cola]: así se conserva el orden y el hilo
 * principal puede poner un límite a la espera. La referencia global a la Surface
 * se borra solo cuando mpv ya la soltó, de modo que ni siquiera un límite vencido
 * deja a mpv con un objeto Java borrado (el SIGSEGV del que avisa media_kit).
 *
 * El handle de mpv es del reproductor de Dart. No se puede destruir hasta que
 * [desasocia] avise: con mpv atascado, la cola aún lo está usando.
 */
internal class MpvPlaneBinding<S : Any>(
    private val motor: MotorPlano<S>,
    private val cola: ColaMpv,
    private val enPrincipal: (() -> Unit) -> Unit,
    private val baliza: (String, Array<out Pair<String, Any?>>) -> Unit,
    private val despues: (ms: Long, tarea: () -> Unit) -> Unit,
    private val aviso: (evento: String, datos: Map<String, Any>) -> Unit,
) {
    // Solo se tocan desde el hilo principal.
    private var handle = 0L
    private var hwdec = "mediacodec"
    private var salida: String? = null
    private var surface: S? = null
    private var tamano = ""
    private var medida = 0

    // Solo se tocan desde [cola].
    private var referencia = 0L
    private var manejado = 0L
    private var veces = 0

    /** Ningún reproductor tiene el plano. */
    val libre get() = handle == 0L

    /** [salida] nula = la del motor (`mediacodec_embed`); «gpu» para decodificar por software. */
    fun asocia(nuevo: Long, decodificador: String, salida: String? = null) {
        // Sin esperar: el enganche del nuevo va detrás en la misma cola.
        if (handle != 0L && handle != nuevo) suelta("cambio_reproductor")
        handle = nuevo
        hwdec = decodificador
        this.salida = salida
        engancha()
    }

    /** Superficie nueva, o la misma cuando la actividad vuelve de estar parada. */
    fun superficie(nueva: S) {
        surface = nueva
        engancha()
    }

    /**
     * Con `vo=gpu` pinta mpv y solo se entera del tamaño nuevo si se le dice; con
     * MediaCodec lo escala el compositor.
     *
     * En pausa no basta con una vez: ese único dibujo cae en el búfer que EGL ya
     * tenía pedido con el tamaño viejo, y se queda en pantalla recortado o
     * encogido. Hacen falta más dibujos, y mpv ignora un valor igual al que tiene:
     * se le da uno distinto y otra vez el bueno.
     */
    fun mide(ancho: Int, alto: Int) {
        tamano = "${ancho}x$alto"
        val esta = ++medida
        val h = handle
        val t = tamano
        if (h == 0L || (salida ?: motor.salida) != GPU) return
        cola.encola {
            if (manejado != h) return@encola
            motor.propiedad(h, "android-surface-size", t)
            if (motor.texto(h, "pause") != "yes") return@encola
            enPrincipal {
                repinta(esta, h, "${ancho}x${alto + 2}") { repinta(esta, h, t) {} }
            }
        }
    }

    /** Un dibujo más, si entretanto no ha cambiado el tamaño ni el reproductor. */
    private fun repinta(cual: Int, h: Long, valor: String, luego: () -> Unit) = despues(REPINTA_MS) {
        if (cual == medida && h == handle) {
            cola.encola { if (manejado == h) motor.propiedad(h, "android-surface-size", valor) }
            luego()
        }
    }

    private fun engancha() {
        val s = surface ?: return
        val h = handle
        val decodificador = hwdec
        val vo = salida ?: motor.salida
        val t = tamano
        if (h == 0L) return
        cola.encola {
            // La validez se mira aquí: con la cola atascada pudo pasar mucho rato.
            if (referencia != 0L || !motor.valida(s)) return@encola
            val t0 = System.nanoTime()
            val ref = motor.nuevaReferencia(s)
            // EL ORDEN IMPORTA: `wid` antes de `vo`, y `vid` al final para que el
            // decodificador se abra ya con la superficie puesta.
            motor.propiedad(h, "vo", "null")
            val a = motor.propiedad(h, "wid", ref.toString())
            motor.propiedad(h, "hwdec", decodificador)
            if (vo == GPU) {
                motor.propiedad(h, "gpu-context", "android")
                motor.propiedad(h, "opengl-es", "yes")
                if (t.isNotEmpty()) motor.propiedad(h, "android-surface-size", t)
            }
            val b = motor.propiedad(h, "vo", vo)
            val c = motor.propiedad(h, "vid", "auto")
            referencia = ref
            manejado = h
            veces++
            val n = veces
            emite("ENGANCHADO", "vez" to n, "ms" to milis(t0), "wid" to a, "vo" to b, "vid" to c)
            enPrincipal {
                aviso("enganchado", mapOf("handle" to h, "vez" to n, "ok" to (a >= 0 && b >= 0)))
            }
        }
    }

    /** Pide a mpv que suelte la Surface. No espera: ver [superficiePerdida]. */
    fun suelta(motivo: String): Future<*> = cola.encola {
        if (referencia == 0L) return@encola
        val t0 = System.nanoTime()
        val h = manejado
        if (motor.texto(h, "current-tracks/audio/id").isEmpty()) {
            // Sin audio, `vid=no` dejaría a mpv sin ninguna pista y daría el
            // título por terminado (visto, siguiente episodio…) al salir a
            // INICIO. Cambiar el `vo` ya cierra MediaCodec y rehace el
            // decodificador. `vo` ANTES que `hwdec`: al revés, un fotograma de
            // software llega a la salida vieja, mpv da la pista por mala y
            // también termina el archivo.
            motor.propiedad(h, "vo", "null")
            motor.propiedad(h, "hwdec", "no")
        } else {
            motor.propiedad(h, "vid", "no")
            motor.propiedad(h, "vo", "null")
        }
        motor.propiedad(h, "wid", "0")
        motor.borrarReferencia(referencia)
        referencia = 0L
        manejado = 0L
        emite("SOLTADO", "motivo" to motivo, "ms" to milis(t0))
        enPrincipal { aviso("soltado", mapOf("handle" to h, "motivo" to motivo)) }
    }

    /** `surfaceDestroyed`: no puede volver hasta que mpv la suelte, con límite. */
    fun superficiePerdida(): Boolean {
        surface = null
        return espera(suelta("superficie_destruida"))
    }

    /**
     * Fin del reproductor [cual]. [alTerminar] corre en el hilo principal cuando
     * ya nada de aquí usa su handle; antes no se puede destruir.
     */
    fun desasocia(cual: Long, alTerminar: () -> Unit = {}) {
        if (cual == handle && cual != 0L) {
            handle = 0L
            suelta("cierre")
        }
        // Si no era el vigente, lo suyo ya está en la cola: basta con ir detrás.
        cola.encola { enPrincipal(alTerminar) }
    }

    /**
     * Lee propiedades sin parar el hilo principal. Va por la misma cola que el
     * cierre, así que nunca toca un handle ya destruido; `null` si [cual] ya no
     * es el reproductor del plano.
     */
    fun lee(cual: Long, nombres: List<String>, alTerminar: (Map<String, String>?) -> Unit) {
        if (cual != handle || cual == 0L) return alTerminar(null)
        cola.encola {
            val r = nombres.associateWith { motor.texto(cual, it) }
            enPrincipal { alTerminar(r) }
        }
    }

    /** Cuánto cuenta mpv de lo que hace; lo recibe media_kit (`player.stream.log`). */
    fun registro(cual: Long, nivel: String) {
        if (cual == handle && cual != 0L) cola.encola { motor.registro(cual, nivel) }
    }

    /** La actividad se va. [alTerminar], como en [desasocia]. */
    fun cierra(alTerminar: () -> Unit = {}) {
        surface = null
        handle = 0L
        espera(suelta("cierre"))
        cola.encola { enPrincipal(alTerminar) }
    }

    private fun espera(tarea: Future<*>): Boolean = cola.espera(tarea).also {
        if (!it) emite("ERROR", "que" to "mpv no soltó la superficie a tiempo")
    }

    private fun milis(desde: Long) = (System.nanoTime() - desde) / 1_000_000

    private fun emite(que: String, vararg datos: Pair<String, Any?>) = baliza(que, datos)

    private companion object {
        const val GPU = "gpu"

        /** Da tiempo a que mpv dibuje y entregue cada tamaño por separado. */
        const val REPINTA_MS = 100L
    }
}
