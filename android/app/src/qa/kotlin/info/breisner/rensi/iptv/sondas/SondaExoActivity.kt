package info.breisner.rensi.iptv.sondas

import android.app.Activity
import android.os.Bundle
import info.breisner.rensi.iptv.videoplane.Baliza
import info.breisner.rensi.iptv.videoplane.VideoPlaneView

/** S3 · Referencia: ExoPlayer sobre SurfaceView. «Lo que esta TV sabe hacer». */
class SondaExoActivity : Activity() {
    private lateinit var base: SondaBase
    private var exo: ExoEnPlano? = null
    private var serie: SerieAperturas? = null

    override fun onCreate(estado: Bundle?) {
        super.onCreate(estado)
        val vista = VideoPlaneView(this)
        setContentView(vista)
        base = SondaBase(this, "S3", vista)
        val url = base.url() ?: return finish()
        if (SerieAperturas.pedida(intent)) {
            serie = SerieAperturas(intent, ExoRepetido(this, vista, base.muda), { vista.superficie }).also { it.empieza() }
            return
        }
        exo = ExoEnPlano(this, vista, base.muda).also { e ->
            e.abre(url, intent.getLongExtra("inicio_ms", 0))
            base.late(e::late)
        }
    }

    override fun onStop() {
        super.onStop()
        Baliza.emite("ACTIVIDAD", "estado" to "parada")
        exo?.motor?.pause()
    }

    override fun onStart() {
        super.onStart()
        Baliza.emite("ACTIVIDAD", "estado" to "arrancada")
        exo?.motor?.play()
    }

    override fun onDestroy() {
        base.para()
        serie?.para()
        exo?.cierra()
        Baliza.emite("FIN")
        super.onDestroy()
    }
}

/** Un ExoPlayer nuevo por apertura, sobre la misma vista (S4d). */
class ExoRepetido(
    private val contexto: android.content.Context, private val vista: VideoPlaneView, private val muda: Boolean,
) : Reproductor {
    @Volatile private var actual: ExoEnPlano? = null
    private val principal = android.os.Handler(android.os.Looper.getMainLooper())

    override fun abre(url: String, inicioMs: Long, listo: () -> Unit) {
        actual = ExoEnPlano(contexto, vista, muda).also { it.abre(url, inicioMs) }
        listo()
    }

    override fun cierra(listo: () -> Unit) {
        actual?.late()
        actual?.cierra()
        actual = null
        listo()
    }

    override fun posicionMs(): Long? {
        principal.post { actual?.actualiza() }
        return actual?.posicionMs
    }
}
