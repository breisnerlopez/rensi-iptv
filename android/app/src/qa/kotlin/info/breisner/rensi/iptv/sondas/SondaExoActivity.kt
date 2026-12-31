package info.breisner.rensi.iptv.sondas

import android.app.Activity
import android.os.Bundle
import info.breisner.rensi.iptv.videoplane.Baliza
import info.breisner.rensi.iptv.videoplane.VideoPlaneView

/** S3 · Referencia: ExoPlayer sobre SurfaceView. «Lo que esta TV sabe hacer». */
class SondaExoActivity : Activity() {
    private lateinit var base: SondaBase
    private var exo: ExoEnPlano? = null

    override fun onCreate(estado: Bundle?) {
        super.onCreate(estado)
        val vista = VideoPlaneView(this)
        setContentView(vista)
        base = SondaBase(this, "S3", vista)
        val url = base.url() ?: return finish()
        exo = ExoEnPlano(this, vista).also { e ->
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
        exo?.cierra()
        Baliza.emite("FIN")
        super.onDestroy()
    }
}
