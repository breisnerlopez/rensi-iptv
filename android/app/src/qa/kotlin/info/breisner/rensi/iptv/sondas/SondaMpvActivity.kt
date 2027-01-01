package info.breisner.rensi.iptv.sondas

import android.app.Activity
import android.os.Bundle
import android.view.Surface
import info.breisner.rensi.iptv.videoplane.Baliza
import info.breisner.rensi.iptv.videoplane.MotorMpv
import info.breisner.rensi.iptv.videoplane.MpvNativo
import info.breisner.rensi.iptv.videoplane.VideoPlaneView
import info.breisner.rensi.iptv.videoplane.uneConMpv
import kotlin.concurrent.thread
import kotlin.math.roundToInt

/**
 * S4a · mpv sobre SurfaceView, sin Flutter en el proceso de pintado. Aísla el
 * motor: si S3 va por el plano de vídeo y esta no, el problema es de mpv.
 * Con el extra `aperturas` repite el ciclo completo en el mismo proceso (S4d).
 */
class SondaMpvActivity : Activity(), VideoPlaneView.Oyente, Reproductor {
    private lateinit var base: SondaBase
    private lateinit var vista: VideoPlaneView
    private val union = uneConMpv { evento, _ -> if (evento == "enganchado") alVolver() }
    private val lector = LectorMpv()
    private var serie: SerieAperturas? = null
    private var mpv = 0L
    private var eventos: Thread? = null
    private var enganches = 0
    private var ancho = 0
    private var alto = 0

    @Volatile private var viva = false

    override fun onCreate(estado: Bundle?) {
        super.onCreate(estado)
        vista = VideoPlaneView(this)
        vista.oyente = this
        setContentView(vista)
        base = SondaBase(this, "S4a", vista)
        MotorMpv.salida = intent.getStringExtra("vo") ?: "mediacodec_embed"
        val url = base.url() ?: return finish()
        if (SerieAperturas.pedida(intent)) {
            serie = SerieAperturas(intent, this, { vista.superficie }).also { it.empieza() }
        } else {
            abre(url, intent.getLongExtra("inicio_ms", 0)) {}
        }
        base.late(lector::late)
    }

    override fun posicionMs(): Long? =
        lector.lee("time-pos")?.get("time-pos")?.toDoubleOrNull()?.let { (it * 1000).toLong() }

    override fun abre(url: String, inicioMs: Long, listo: () -> Unit) {
        mpv = MpvNativo.crear()
        if (mpv == 0L) {
            Baliza.emite("ERROR", "que" to "libmpv no disponible")
            return
        }
        // Los mismos valores que fija media_kit, para medir lo que usará la app.
        mapOf(
            "vid" to "no", "vo" to "null", "ao" to "opensles", "config" to "no",
            "idle" to "yes", "keep-open" to "yes", "force-window" to "yes", "osc" to "no",
            "osd-level" to "0", "cache" to "yes", "cache-on-disk" to "no",
            "demuxer-max-bytes" to "64MiB", "demuxer-max-back-bytes" to "16MiB",
            "hwdec-codecs" to "h264,hevc,mpeg4,mpeg2video,vp8,vp9,av1",
            "sub-visibility" to "no", "loop-file" to "inf",
            "start" to (inicioMs / 1000.0).toString(), "mute" to if (base.muda) "yes" else "no",
        ).plus(base.opcionesMpv).forEach { (n, v) ->
            val r = MpvNativo.opcion(mpv, n, v)
            if (r < 0) Baliza.emite("AVISO", "opcion" to n, "codigo" to r)
        }
        val r = MpvNativo.inicializar(mpv)
        Baliza.emite("MPV", "inicializa" to r, "version" to MpvNativo.texto(mpv, "mpv-version"))
        MpvNativo.observar(mpv, "video-params/dw")
        MpvNativo.observar(mpv, "hwdec-current")
        enganches = 0
        viva = true
        eventos = escucha(mpv)
        lector.usa(mpv)
        union.asocia(mpv, intent.getStringExtra("hwdec") ?: "mediacodec")
        MpvNativo.orden(mpv, arrayOf("loadfile", url))
        vista.mantenEncendida(true)
        listo()
    }

    /** Suelta superficie y decodificador, y destruye mpv; en ese orden. */
    override fun cierra(listo: () -> Unit) {
        val hilo = eventos
        lector.late()
        val libre = lector.suelta()
        val h = mpv
        mpv = 0L
        eventos = null
        union.desasocia(h) {
            if (!libre) return@desasocia // sin `listo`: la serie lo cuenta como cierre colgado
            viva = false
            // Destruir puede tardar (cierra la red): fuera del hilo principal.
            thread(name = "sonda-cierre") {
                hilo?.join()
                listo()
            }
        }
    }

    private fun escucha(h: Long): Thread = thread(name = "sonda-mpv") {
        while (viva) {
            val bytes = MpvNativo.esperar(h, 0.5) ?: continue
            val (id, a, b) = (bytes.toString(Charsets.UTF_8) + "\u001f\u001f").split('\u001f')
            when (id.toInt()) {
                1 -> break
                2 -> Baliza.emite("MPV_REGISTRO", "modulo" to a, "texto" to b)
                7 -> Baliza.emite("FIN_ARCHIVO", "motivo" to a, "error" to b)
                8 -> Baliza.emite("ARCHIVO_ABIERTO")
                21 -> Baliza.emite(
                    "PRIMER_FOTOGRAMA", "pos" to MpvNativo.texto(h, "time-pos"),
                    "vo" to MpvNativo.texto(h, "vo-configured"),
                )
                22 -> if (a == "hwdec-current") Baliza.emite("DECODIFICADOR", "hwdec" to b) else tamano(h)
            }
        }
        MpvNativo.destruir(h)
        Baliza.emite("MPV", "destruido" to true)
    }

    private fun tamano(h: Long) {
        val dw = MpvNativo.texto(h, "video-params/dw").toIntOrNull() ?: return
        val dh = MpvNativo.texto(h, "video-params/dh").toIntOrNull() ?: return
        Baliza.emite(
            "VIDEO", "bufer" to "${MpvNativo.texto(h, "video-params/w")}x${MpvNativo.texto(h, "video-params/h")}",
            "pantalla" to "${dw}x$dh", "formato" to MpvNativo.texto(h, "video-params/pixelformat"),
            "codec" to MpvNativo.texto(h, "video-format"), "fps" to MpvNativo.texto(h, "container-fps"),
            "color" to MpvNativo.texto(h, "video-params/primaries"), "gamma" to MpvNativo.texto(h, "video-params/gamma"),
        )
        runOnUiThread {
            ancho = dw
            alto = dh
            ajusta()
        }
    }

    private fun ajusta() {
        if (ancho == 0 || alto == 0 || vista.width == 0) return
        val h = minOf(vista.height.toFloat(), vista.width.toFloat() * alto / ancho)
        val w = (h * ancho / alto).roundToInt()
        vista.coloca((vista.width - w) / 2, (vista.height - h.roundToInt()) / 2, w, h.roundToInt())
    }

    private fun alVolver() {
        if (enganches++ > 0 && mpv != 0L) MpvNativo.orden(mpv, arrayOf("seek", "0", "relative+exact"))
    }

    override fun superficieLista(surface: Surface) = union.superficie(surface)
    override fun superficieCambia(ancho: Int, alto: Int) = union.mide(ancho, alto)

    override fun superficieMuere() {
        union.superficiePerdida()
    }
    override fun contenedorCambia(ancho: Int, alto: Int) = ajusta()

    override fun onStop() {
        super.onStop()
        Baliza.emite("ACTIVIDAD", "estado" to "parada")
        if (mpv != 0L) MpvNativo.propiedad(mpv, "pause", "yes")
    }

    override fun onStart() {
        super.onStart()
        Baliza.emite("ACTIVIDAD", "estado" to "arrancada")
        if (mpv != 0L) MpvNativo.propiedad(mpv, "pause", "no")
    }

    override fun onDestroy() {
        base.para()
        serie?.para()
        cierra {}
        // La superficie puede morir después de esto: ya no hay a quién avisar.
        vista.oyente = null
        union.cierra()
        Baliza.emite("FIN")
        super.onDestroy()
    }
}
