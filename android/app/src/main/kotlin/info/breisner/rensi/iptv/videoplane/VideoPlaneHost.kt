package info.breisner.rensi.iptv.videoplane

import android.app.Activity
import android.app.Application
import android.content.Context
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.os.Bundle
import android.view.Surface
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Pone el plano de vídeo DEBAJO de la vista de Flutter y lo gobierna por canal.
 *
 * Uso desde la actividad (ver `docs/PLANO-VIDEO.md`):
 *  - `getTransparencyMode()` → transparente si [activoPara];
 *  - `configureFlutterEngine` → [conecta]; `cleanUpFlutterEngine` → [cierra].
 */
class VideoPlaneHost(private val activity: Activity) :
    MethodChannel.MethodCallHandler, VideoPlaneView.Oyente, Application.ActivityLifecycleCallbacks {

    val vista = VideoPlaneView(activity)
    private var canal: MethodChannel? = null
    private val union = uneConMpv { evento, datos -> canal?.invokeMethod(evento, datos) }
    private var parada = false
    private var propia = true
    private var cerrado = false

    /**
     * [insertar] = false cuando la vista la coloca otro (vista de plataforma de
     * la composición híbrida).
     */
    fun conecta(mensajero: BinaryMessenger, insertar: Boolean = true) {
        propia = insertar
        vista.oyente = this
        canal = MethodChannel(mensajero, CANAL).also { it.setMethodCallHandler(this) }
        vigente = this
        // El motor de Flutter sobrevive a la actividad: si Dart tenía un vídeo
        // abierto en la actividad anterior, tiene que volver a pedir superficie.
        canal?.invokeMethod("plano_nuevo", null)
        activity.application.registerActivityLifecycleCallbacks(this)
        // Lo que se ve en las bandas y en cualquier hueco sin vídeo.
        activity.window.setBackgroundDrawable(ColorDrawable(Color.BLACK))
        if (insertar) {
            vista.visibility = View.GONE
            // `configureFlutterEngine` corre antes de `setContentView`, que vacía
            // el contenedor: se espera al siguiente turno del hilo principal.
            activity.window.decorView.post { inserta() }
        }
    }

    private fun inserta() {
        if (!propia || vista.parent != null || activity.isDestroyed) return
        activity.findViewById<ViewGroup>(android.R.id.content)?.addView(
            vista, 0,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT,
            ),
        )
    }

    fun cierra() {
        cerrado = true
        activity.application.unregisterActivityLifecycleCallbacks(this)
        // El canal sigue atendiendo hasta que mpv suelte de verdad: sin quien
        // conteste a «cerrar», Dart daría el reproductor por libre y lo destruiría.
        union.cierra {
            // Una actividad nueva pudo registrar ya su canal sobre el mismo motor.
            if (vigente === this) {
                canal?.setMethodCallHandler(null)
                vigente = null
            }
            canal = null
        }
        vista.oyente = null
        (vista.parent as? ViewGroup)?.removeView(vista)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "disponible" -> result.success(MpvNativo.utilizable)
            "abrir" -> {
                val handle = call.argument<Number>("handle")?.toLong() ?: 0L
                if (handle == 0L || cerrado || !MpvNativo.utilizable) {
                    result.error("sin_plano", "Plano de vídeo no disponible", null)
                    return
                }
                inserta()
                vista.visibility = View.VISIBLE
                union.asocia(handle, call.argument<String>("hwdec") ?: "mediacodec", call.argument<String>("salida"))
                result.success(mapOf("ancho" to vista.width, "alto" to vista.height))
            }
            // Contesta cuando mpv ya soltó todo, tarde lo que tarde: hasta
            // entonces Dart no puede destruir el reproductor.
            "cerrar" -> union.desasocia(call.argument<Number>("handle")?.toLong() ?: 0L) {
                // Un cierre tardío del reproductor viejo no debe tapar al nuevo.
                if (union.libre) {
                    vista.mantenEncendida(false)
                    vista.visibility = View.GONE
                }
                result.success(null)
            }
            "leer" -> union.lee(
                call.argument<Number>("handle")?.toLong() ?: 0L,
                call.argument<List<String>>("nombres").orEmpty(),
                result::success,
            )
            "registro" -> {
                union.registro(
                    call.argument<Number>("handle")?.toLong() ?: 0L, call.argument<String>("nivel") ?: "error",
                )
                result.success(null)
            }
            "geometria" -> {
                vista.coloca(
                    call.argument<Int>("x") ?: 0, call.argument<Int>("y") ?: 0,
                    call.argument<Int>("ancho") ?: 1, call.argument<Int>("alto") ?: 1,
                )
                result.success(null)
            }
            "cadencia" -> result.success(vista.cadencia((call.arguments as? Number)?.toFloat() ?: 0f))
            "mantenerEncendida" -> {
                vista.mantenEncendida(call.arguments == true)
                result.success(null)
            }
            "muestra" -> vista.muestra { codigo, luma, huella ->
                result.success(mapOf("codigo" to codigo, "luma" to luma, "huella" to huella))
            }
            else -> result.notImplemented()
        }
    }

    override fun superficieLista(surface: Surface) {
        if (!parada) union.superficie(surface)
    }

    override fun superficieCambia(ancho: Int, alto: Int) = union.mide(ancho, alto)

    override fun superficieMuere() {
        union.superficiePerdida()
    }

    override fun contenedorCambia(ancho: Int, alto: Int) {
        canal?.invokeMethod("contenedor", mapOf("ancho" to ancho, "alto" to alto))
    }

    // Desenganche anticipado: al parar la actividad la Surface muere enseguida,
    // pero no siempre (depende del fabricante). Se suelta ya y se repone al volver.
    // Sin esperar: de eso se encarga `surfaceDestroyed`, y así no se suman.
    override fun onActivityStopped(a: Activity) {
        if (a !== activity) return
        parada = true
        union.suelta("actividad_parada")
    }

    override fun onActivityStarted(a: Activity) {
        if (a !== activity) return
        parada = false
        if (vista.viva) union.superficie(vista.superficie.holder.surface)
    }

    override fun onActivityCreated(a: Activity, estado: Bundle?) {}
    override fun onActivityResumed(a: Activity) {}
    override fun onActivityPaused(a: Activity) {}
    override fun onActivitySaveInstanceState(a: Activity, estado: Bundle) {}
    override fun onActivityDestroyed(a: Activity) {}

    companion object {
        private var vigente: VideoPlaneHost? = null

        const val CANAL = "info.breisner.rensi.iptv/videoplane"

        /**
         * ¿Debe esta actividad nacer con la vista de Flutter transparente? El modo
         * se fija al crear la vista, así que se lee la preferencia desde aquí.
         * En automático, solo en una TV MediaTek ([MediaTekTv]).
         */
        fun activoPara(context: Context, esTelevision: Boolean): Boolean {
            if (!esTelevision) return false
            // `all` y no `getString`: una copia de seguridad manipulada podría traer
            // otro tipo, y esto corre antes de que nada pueda avisar.
            val valor = context
                .getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .all["flutter.video_surface"]
            return MediaTekTv.quierePlano(valor) { MediaTekTv.esta }
        }
    }
}
