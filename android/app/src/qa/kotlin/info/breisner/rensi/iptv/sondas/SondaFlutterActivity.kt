package info.breisner.rensi.iptv.sondas

import android.content.Context
import android.graphics.Rect
import android.os.Bundle
import android.view.View
import info.breisner.rensi.iptv.videoplane.Baliza
import info.breisner.rensi.iptv.videoplane.MotorMpv
import info.breisner.rensi.iptv.videoplane.VideoPlaneHost
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterSurfaceView
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.android.TransparencyMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterShellArgs
import io.flutter.embedding.engine.renderer.FlutterRenderer
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/**
 * S0, S3b, S4b y S4c · El vídeo con una capa de Flutter encima.
 *
 * Extras:
 *  - `ruta`: `plano` (por defecto) o `textura` (S0, lo que hace Rensi hoy).
 *  - `motor`: `mpv` (por defecto) o `exo` (S3b; solo con `ruta=plano`).
 *  - `modo`: cómo se compone Flutter sobre el plano:
 *      `superficie`  Flutter en su propia superficie transparente, encima de todo;
 *      `intermedia`  igual, pero por debajo de la ventana (setZOrderMediaOverlay);
 *      `textura`     Flutter dibujado dentro de la ventana (TextureView);
 *      `hibrida`     Flutter opaco y el vídeo como vista de plataforma.
 *  - `impeller`: `false` para pintar con Skia.
 *  - `surface_texture`: `true` = texturas de Flutter por SurfaceTexture y no por ImageReader.
 *  - `vo`: salida de mpv en el plano (`mediacodec_embed` o `gpu`).
 *  - `aperturas`: más de 1 = S4d, ver [SerieAperturas].
 *  - `cierre` (S0): `directo` (cerrar el reproductor sin más, como la app que
 *    falló en la TV) u `ordenado` (soltar antes decodificador y superficie).
 */
class SondaFlutterActivity : FlutterActivity() {
    private lateinit var base: SondaBase
    private var plano: VideoPlaneHost? = null
    private var exo: ExoEnPlano? = null
    private var canal: MethodChannel? = null
    private val lector = LectorMpv()
    private var serie: SerieAperturas? = null
    private var vistaFlutter: FlutterSurfaceView? = null

    private val porTextura get() = intent.getStringExtra("ruta") == "textura"
    private val conExo get() = intent.getStringExtra("motor") == "exo"
    private val modo get() = intent.getStringExtra("modo") ?: "superficie"
    private val transparente get() = !porTextura && modo != "hibrida"

    override fun getDartEntrypointFunctionName() = "sondaMain"
    override fun shouldDestroyEngineWithHost() = true

    override fun getTransparencyMode() =
        if (transparente) TransparencyMode.transparent else TransparencyMode.opaque

    override fun getRenderMode() =
        if (transparente && modo == "textura") RenderMode.texture else RenderMode.surface

    override fun getFlutterShellArgs(): FlutterShellArgs = super.getFlutterShellArgs().apply {
        if (intent.hasExtra("impeller")) {
            remove(FlutterShellArgs.ARG_ENABLE_IMPELLER)
            remove(FlutterShellArgs.ARG_DISABLE_IMPELLER)
            add("--enable-impeller=${intent.getBooleanExtra("impeller", true)}")
        }
    }

    override fun onFlutterSurfaceViewCreated(vista: FlutterSurfaceView) {
        vistaFlutter = vista
        if (transparente && modo == "intermedia") {
            // El orden «encima de todo» que pone Flutter gana si no se retira.
            vista.setZOrderOnTop(false)
            vista.setZOrderMediaOverlay(true)
        }
    }

    override fun configureFlutterEngine(motor: FlutterEngine) {
        super.configureFlutterEngine(motor)
        MotorMpv.salida = intent.getStringExtra("vo") ?: "mediacodec_embed"
        @Suppress("VisibleForTests")
        FlutterRenderer.debugForceSurfaceProducerGlTextures = intent.getBooleanExtra("surface_texture", false)
        val mensajero = motor.dartExecutor.binaryMessenger
        if (!porTextura) {
            plano = VideoPlaneHost(this).also { p ->
                p.conecta(mensajero, insertar = modo != "hibrida")
                if (conExo) {
                    if (!SerieAperturas.pedida(intent)) exo = ExoEnPlano(this, p.vista, !intent.getBooleanExtra("sonido", false))
                    p.vista.visibility = View.VISIBLE
                }
                if (modo == "hibrida") {
                    p.vista.visibility = View.VISIBLE
                    motor.platformViewsController.registry.registerViewFactory(
                        "rensi/plano",
                        object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
                            override fun create(c: Context, id: Int, args: Any?) = object : PlatformView {
                                override fun getView(): View = p.vista
                                override fun dispose() {}
                            }
                        },
                    )
                }
            }
        }
        val sonda = when {
            porTextura -> "S0"
            conExo -> "S3b"
            else -> "S4b"
        }
        base = SondaBase(this, sonda, plano?.vista)
        Baliza.emite("COMPOSICION", "modo" to if (porTextura) "textura_flutter" else modo,
            "impeller_pedido" to intent.getBooleanExtra("impeller", true))
        canal = MethodChannel(mensajero, "info.breisner.rensi.iptv/sonda").also { c ->
            c.setMethodCallHandler { llamada, resultado ->
                when (llamada.method) {
                    "config" -> resultado.success(
                        mapOf(
                            "url" to base.url(),
                            "textura" to porTextura,
                            "exo" to conExo,
                            "hibrida" to (modo == "hibrida"),
                            "hwdec" to (intent.getStringExtra("hwdec") ?: "mediacodec"),
                            "inicioMs" to intent.getLongExtra("inicio_ms", 0),
                            "capas" to intent.getBooleanExtra("capas", true),
                            "opciones" to base.opcionesMpv + ("mute" to if (base.muda) "yes" else "no"),
                            "serie" to SerieAperturas.pedida(intent),
                            "ordenado" to (intent.getStringExtra("cierre") == "ordenado"),
                        ),
                    )
                    "abreExo" -> {
                        exo?.abre(base.url() ?: "", intent.getLongExtra("inicio_ms", 0))
                        resultado.success(null)
                    }
                    // Dart: «el reproductor en uso es este» (0 = ninguno). Contesta
                    // cuando ya no queda ninguna lectura sobre el anterior.
                    "reproductor" -> {
                        val h = (llamada.arguments as Number).toLong()
                        if (h != 0L) lector.usa(h)
                        resultado.success(h != 0L || lector.suelta())
                    }
                    "lista" -> {
                        empiezaSerie()
                        resultado.success(null)
                    }
                    "latido" -> {
                        val datos = llamada.arguments<Map<String, Any?>>().orEmpty() +
                            if (porTextura) imagenesRetenidas(motor.renderer) else emptyMap()
                        if (conExo) Baliza.emite("INTERFAZ", *datos.map { it.key to it.value }.toTypedArray())
                        else lector.late(datos)
                        resultado.success(null)
                    }
                    "baliza" -> {
                        val datos = llamada.argument<Map<String, Any?>>("datos").orEmpty()
                        Baliza.emite(
                            llamada.argument<String>("evento") ?: "?",
                            *datos.map { it.key to it.value }.toTypedArray(),
                        )
                        resultado.success(null)
                    }
                    "termina" -> {
                        resultado.success(null)
                        finish()
                    }
                    else -> resultado.notImplemented()
                }
            }
        }
        base.late {
            exo?.late()
            canal?.invokeMethod("late", null)
        }
    }

    private fun empiezaSerie() {
        val p = plano?.vista
        serie = if (p == null) {
            // Sin plano no hay superficie de vídeo: se mira la de Flutter, solo la
            // parte sin textos ni barra en movimiento.
            val m = resources.displayMetrics
            SerieAperturas(
                intent, EnDart(), { vistaFlutter }, Rect(0, 0, m.widthPixels, m.heightPixels * 6 / 10),
            )
        } else {
            SerieAperturas(intent, if (conExo) ExoRepetido(this, p, base.muda) else EnDart(), { p.superficie })
        }.also { it.empieza() }
    }

    /** El reproductor vive en Dart (media_kit); aquí solo se le dan órdenes. */
    private inner class EnDart : Reproductor {
        override fun abre(url: String, inicioMs: Long, listo: () -> Unit) =
            pide("abre", mapOf("url" to url, "inicioMs" to inicioMs), listo)

        override fun cierra(listo: () -> Unit) = pide("cierra", null, listo)

        override fun posicionMs(): Long? =
            lector.lee("time-pos")?.get("time-pos")?.toDoubleOrNull()?.let { (it * 1000).toLong() }

        private fun pide(que: String, datos: Any?, listo: () -> Unit) {
            canal?.invokeMethod(que, datos, object : MethodChannel.Result {
                override fun success(r: Any?) = listo()
                override fun error(c: String, m: String?, d: Any?) {
                    Baliza.emite("ERROR", "que" to "$que: $m")
                }
                override fun notImplemented() = Baliza.emite("ERROR", "que" to "$que sin atender")
            })
        }
    }

    override fun cleanUpFlutterEngine(motor: FlutterEngine) {
        base.para()
        serie?.para()
        exo?.cierra()
        plano?.cierra()
        canal?.setMethodCallHandler(null)
        canal = null
        super.cleanUpFlutterEngine(motor)
    }

    override fun onStart() {
        super.onStart()
        Baliza.emite("ACTIVIDAD", "estado" to "arrancada")
        exo?.motor?.play()
    }

    override fun onStop() {
        super.onStop()
        Baliza.emite("ACTIVIDAD", "estado" to "parada")
        exo?.motor?.pause()
    }

    override fun onDestroy() {
        super.onDestroy()
        Baliza.emite("FIN")
        // El motor de Dart de la sonda muere con ella; un mpv aún vivo llamaría a
        // un isolate que ya no existe. En la app real el motor sobrevive.
        if (isFinishing) android.os.Process.killProcess(android.os.Process.myPid())
    }

    override fun onCreate(estado: Bundle?) {
        super.onCreate(null) // sin restaurar: cada lanzamiento empieza limpio
    }
}
