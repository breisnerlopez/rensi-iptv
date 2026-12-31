package info.breisner.rensi.iptv.sondas

import android.app.Activity
import android.os.Bundle
import android.view.Surface
import info.breisner.rensi.iptv.videoplane.Baliza
import info.breisner.rensi.iptv.videoplane.MpvPlaneBinding
import info.breisner.rensi.iptv.videoplane.MpvNativo
import info.breisner.rensi.iptv.videoplane.VideoPlaneView
import kotlin.concurrent.thread
import kotlin.math.roundToInt

/**
 * S4a · mpv sobre SurfaceView, sin Flutter en el proceso de pintado. Aísla el
 * motor: si S3 va por el plano de vídeo y esta no, el problema es de mpv.
 */
class SondaMpvActivity : Activity(), VideoPlaneView.Oyente {
    private lateinit var base: SondaBase
    private lateinit var vista: VideoPlaneView
    private val union = MpvPlaneBinding { evento, _ -> if (evento == "enganchado") alVolver() }
    private var mpv = 0L
    private var veces = 0
    private var ancho = 0
    private var alto = 0

    @Volatile private var viva = true

    override fun onCreate(estado: Bundle?) {
        super.onCreate(estado)
        vista = VideoPlaneView(this)
        vista.oyente = this
        setContentView(vista)
        base = SondaBase(this, "S4a", vista)
        val url = base.url() ?: return finish()
        mpv = MpvNativo.crear()
        if (mpv == 0L) {
            Baliza.emite("ERROR", "que" to "libmpv no disponible")
            return finish()
        }
        // Los mismos valores que fija media_kit, para medir lo que usará la app.
        mapOf(
            "vid" to "no", "vo" to "null", "ao" to "opensles", "config" to "no",
            "idle" to "yes", "keep-open" to "yes", "force-window" to "yes", "osc" to "no",
            "osd-level" to "0", "cache" to "yes", "cache-on-disk" to "no",
            "demuxer-max-bytes" to "64MiB", "demuxer-max-back-bytes" to "16MiB",
            "hwdec-codecs" to "h264,hevc,mpeg4,mpeg2video,vp8,vp9,av1",
            "sub-visibility" to "no", "loop-file" to "inf",
            "start" to (intent.getLongExtra("inicio_ms", 0) / 1000.0).toString(),
        ).forEach { (n, v) ->
            val r = MpvNativo.opcion(mpv, n, v)
            if (r < 0) Baliza.emite("AVISO", "opcion" to n, "codigo" to r)
        }
        val r = MpvNativo.inicializar(mpv)
        Baliza.emite("MPV", "inicializa" to r, "version" to MpvNativo.texto(mpv, "mpv-version"))
        MpvNativo.observar(mpv, "video-params/dw")
        MpvNativo.observar(mpv, "hwdec-current")
        escucha(mpv)
        union.asocia(mpv, intent.getStringExtra("hwdec") ?: "mediacodec")
        MpvNativo.orden(mpv, arrayOf("loadfile", url))
        vista.mantenEncendida(true)
        base.late(::late)
    }

    private fun escucha(h: Long) = thread(name = "sonda-mpv") {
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
        if (veces++ > 0 && mpv != 0L) MpvNativo.orden(mpv, arrayOf("seek", "0", "relative+exact"))
    }

    private fun late() {
        val h = mpv
        if (h == 0L) return
        Baliza.emite(
            "LATIDO", "pos" to MpvNativo.texto(h, "time-pos"), "pausa" to MpvNativo.texto(h, "pause"),
            "vid" to MpvNativo.texto(h, "vid"), "hwdec" to MpvNativo.texto(h, "hwdec-current"),
            "vo" to MpvNativo.texto(h, "current-vo"),
            "perdidos_vo" to MpvNativo.texto(h, "frame-drop-count"),
            "perdidos_dec" to MpvNativo.texto(h, "decoder-frame-drop-count"),
            "fotograma" to MpvNativo.texto(h, "estimated-frame-number"),
            "avsync" to MpvNativo.texto(h, "avsync"),
        )
    }

    override fun superficieLista(surface: Surface) = union.superficie(surface)
    override fun superficieMuere() = union.superficiePerdida()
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
        union.cierra() // suelta la superficie antes de que el hilo destruya mpv
        mpv = 0L
        viva = false
        Baliza.emite("FIN")
        super.onDestroy()
    }
}
