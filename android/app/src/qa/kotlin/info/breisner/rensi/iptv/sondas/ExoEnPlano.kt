package info.breisner.rensi.iptv.sondas

import android.content.Context
import android.view.Surface
import androidx.annotation.OptIn
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import info.breisner.rensi.iptv.videoplane.Baliza
import info.breisner.rensi.iptv.videoplane.VideoPlaneView
import kotlin.math.roundToInt

/** ExoPlayer sobre un [VideoPlaneView], con balizas. Lo usan S3 y S3b. */
@OptIn(UnstableApi::class)
class ExoEnPlano(context: Context, private val vista: VideoPlaneView, muda: Boolean) : VideoPlaneView.Oyente {
    /** Posición leída por última vez en el hilo principal; la usa la serie S4d. */
    @Volatile var posicionMs = 0L
        private set

    val motor: ExoPlayer = ExoPlayer.Builder(context)
        .setMediaSourceFactory(
            DefaultMediaSourceFactory(
                DefaultDataSource.Factory(
                    context,
                    // Los paneles IPTV redirigen entre http y https.
                    DefaultHttpDataSource.Factory().setAllowCrossProtocolRedirects(true),
                ),
            ),
        )
        .build()

    init {
        vista.oyente = this
        if (muda) motor.volume = 0f
        motor.addAnalyticsListener(object : AnalyticsListener {
            override fun onVideoSizeChanged(t: AnalyticsListener.EventTime, v: VideoSize) {
                Baliza.emite("VIDEO", "bufer" to "${v.width}x${v.height}", "par" to v.pixelWidthHeightRatio)
                ajusta()
            }

            override fun onVideoInputFormatChanged(
                t: AnalyticsListener.EventTime, f: Format, r: DecoderReuseEvaluation?,
            ) {
                Baliza.emite(
                    "FORMATO", "mime" to f.sampleMimeType, "codecs" to f.codecs, "fps" to f.frameRate,
                    "color" to f.colorInfo,
                )
            }

            override fun onVideoDecoderInitialized(
                t: AnalyticsListener.EventTime, nombre: String, alAcabar: Long, ms: Long,
            ) = Baliza.emite("DECODIFICADOR", "nombre" to nombre, "ms" to ms)

            override fun onRenderedFirstFrame(t: AnalyticsListener.EventTime, salida: Any, ms: Long) =
                Baliza.emite("PRIMER_FOTOGRAMA", "pos_ms" to motor.currentPosition)

            override fun onVideoDecoderReleased(t: AnalyticsListener.EventTime, nombre: String) =
                Baliza.emite("DECODIFICADOR_SOLTADO", "nombre" to nombre)

            override fun onPlaybackStateChanged(t: AnalyticsListener.EventTime, estado: Int) =
                Baliza.emite("ESTADO", "exo" to estado)

            override fun onPlayerError(t: AnalyticsListener.EventTime, e: PlaybackException) =
                Baliza.emite("ERROR", "que" to e.errorCodeName, "causa" to e.cause?.javaClass?.simpleName)
        })
        // En la segunda apertura (S4d) la superficie ya existe y nadie avisará.
        if (vista.viva) motor.setVideoSurface(vista.superficie.holder.surface)
    }

    fun abre(url: String, inicioMs: Long) {
        motor.setMediaItem(MediaItem.fromUri(url), inicioMs)
        motor.repeatMode = Player.REPEAT_MODE_ONE
        motor.playWhenReady = true
        motor.prepare()
        vista.mantenEncendida(true)
    }

    fun ajusta() {
        val v = motor.videoSize
        if (v.width == 0 || v.height == 0 || vista.width == 0) return
        val aspecto = v.width * v.pixelWidthHeightRatio / v.height
        val alto = minOf(vista.height.toFloat(), vista.width / aspecto)
        val ancho = (alto * aspecto).roundToInt()
        vista.coloca((vista.width - ancho) / 2, (vista.height - alto.roundToInt()) / 2, ancho, alto.roundToInt())
    }

    fun actualiza() {
        posicionMs = motor.currentPosition
    }

    fun late() {
        val c = motor.videoDecoderCounters
        c?.ensureUpdated()
        Baliza.emite(
            "LATIDO", "pos_ms" to motor.currentPosition, "reproduce" to motor.isPlaying,
            "pintados" to c?.renderedOutputBufferCount, "perdidos" to c?.droppedBufferCount,
            "bufer_ms" to motor.totalBufferedDuration,
        )
    }

    fun cierra() {
        vista.oyente = null
        motor.release()
    }

    override fun superficieLista(surface: Surface) = motor.setVideoSurface(surface)

    // Bloquea hasta que el decodificador la suelta (es su contrato).
    override fun superficieMuere() = motor.clearVideoSurface()

    override fun contenedorCambia(ancho: Int, alto: Int) = ajusta()
}
