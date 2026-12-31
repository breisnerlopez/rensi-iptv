package info.breisner.rensi.iptv.videoplane

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.widget.FrameLayout

/**
 * La `SurfaceView` del vídeo dentro de un marco negro.
 *
 * El marco ocupa toda la ventana; la superficie, solo el rectángulo que le
 * calcula Dart (`plane_geometry.dart`): `mediacodec_embed` estira el fotograma
 * hasta llenar la superficie, así que las bandas negras son geometría de vista.
 * El tamaño del búfer NO se fija aquí: lo pone MediaCodec con el de la fuente,
 * y el escalado hasta la pantalla queda para el compositor de hardware.
 */
class VideoPlaneView(context: Context) : FrameLayout(context), SurfaceHolder.Callback {
    interface Oyente {
        fun superficieLista(surface: Surface)

        /** Al volver de aquí la Surface deja de existir. */
        fun superficieMuere()

        fun superficieCambia(ancho: Int, alto: Int) {}

        fun contenedorCambia(ancho: Int, alto: Int) {}
    }

    var oyente: Oyente? = null
    val superficie = SurfaceView(context)
    var viva = false
        private set

    init {
        // Transparente a propósito: el negro lo pone el fondo de la ventana. Un
        // color aquí se pintaría encima del hueco en modo textura.
        setBackgroundColor(Color.TRANSPARENT)
        isFocusable = false
        descendantFocusability = FOCUS_BLOCK_DESCENDANTS
        superficie.isFocusable = false
        superficie.holder.addCallback(this)
        addView(superficie, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
    }

    fun coloca(izquierda: Int, arriba: Int, ancho: Int, alto: Int) {
        val p = LayoutParams(ancho.coerceAtLeast(1), alto.coerceAtLeast(1))
        p.leftMargin = izquierda
        p.topMargin = arriba
        superficie.layoutParams = p
        Baliza.emite("GEOMETRIA", "x" to izquierda, "y" to arriba, "vista" to "${ancho}x$alto")
    }

    fun mantenEncendida(si: Boolean) {
        superficie.keepScreenOn = si
    }

    /** Pista de cadencia para el compositor (Android 11+). 0 la retira. */
    fun cadencia(fps: Float): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R || !viva) return false
        return try {
            superficie.holder.surface.setFrameRate(fps, Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE)
            true
        } catch (_: RuntimeException) {
            false
        }
    }

    /** Ver [muestraDe]. */
    fun muestra(alTerminar: (codigo: Int, luma: Int, huella: String) -> Unit) {
        if (viva) muestraDe(superficie, null, Handler(Looper.getMainLooper()), alTerminar)
        else alTerminar(-1, 0, "-")
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        oyente?.contenedorCambia(w, h)
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        viva = true
        val r = holder.surfaceFrame
        Baliza.emite("SUPERFICIE_CREADA", "tamano" to "${r.width()}x${r.height()}")
        oyente?.superficieLista(holder.surface)
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        Baliza.emite("SUPERFICIE_CAMBIA", "tamano" to "${width}x$height", "formato" to format)
        oyente?.superficieCambia(width, height)
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        val t0 = System.nanoTime()
        oyente?.superficieMuere()
        viva = false
        Baliza.emite("SUPERFICIE_DESTRUIDA", "espera_ms" to (System.nanoTime() - t0) / 1_000_000)
    }
}

/**
 * Copia reducida del último fotograma de [de]: brillo medio y huella. Sirve donde
 * `screencap` devuelve el plano en negro: si la huella cambia, el vídeo avanza de
 * verdad. [region] limita la copia a una parte de la superficie. Se puede llamar
 * desde cualquier hilo; [alTerminar] corre en [hilo].
 */
internal fun muestraDe(
    de: SurfaceView, region: Rect?, hilo: Handler,
    alTerminar: (codigo: Int, luma: Int, huella: String) -> Unit,
) {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N || !de.holder.surface.isValid) {
        alTerminar(-1, 0, "-")
        return
    }
    val mapa = Bitmap.createBitmap(64, 36, Bitmap.Config.ARGB_8888)
    try {
        PixelCopy.request(de, region, mapa, { codigo ->
            if (codigo != PixelCopy.SUCCESS) {
                alTerminar(codigo, 0, "-")
            } else {
                val px = IntArray(64 * 36)
                mapa.getPixels(px, 0, 64, 0, 0, 64, 36)
                val luma = px.sumOf {
                    (Color.red(it) * 299 + Color.green(it) * 587 + Color.blue(it) * 114) / 1000
                } / px.size
                alTerminar(0, luma, Integer.toHexString(px.contentHashCode()))
            }
            mapa.recycle()
        }, hilo)
    } catch (_: IllegalArgumentException) {
        alTerminar(-2, 0, "-")
    }
}
