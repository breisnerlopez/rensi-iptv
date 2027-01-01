package info.breisner.rensi.iptv.cine

import android.app.Activity
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.media.audiofx.DynamicsProcessing
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Display
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Cine en casa: por dónde sale el sonido y qué admite, la compresión del modo
 * noche y los modos de la pantalla. Decide Dart (`lib/services/cinema/`); aquí
 * solo se pregunta al sistema y se aplica.
 */
class CineChannel(private val actividad: Activity, mensajero: BinaryMessenger) :
    MethodChannel.MethodCallHandler {

    private val canal = MethodChannel(mensajero, CANAL).also { it.setMethodCallHandler(this) }
    private val audio = actividad.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private var sesion = 0
    private var noche: DynamicsProcessing? = null

    private val cambios = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(nuevos: Array<out AudioDeviceInfo>) = avisa(nuevos)
        override fun onAudioDevicesRemoved(quitados: Array<out AudioDeviceInfo>) = avisa(quitados)
    }

    init {
        audio.registerAudioDeviceCallback(cambios, Handler(Looper.getMainLooper()))
        actual = this
    }

    fun cierra() {
        // El motor de Flutter sobrevive a la actividad: la nueva puede haberse
        // conectado antes de que esta se despida.
        if (actual === this) {
            canal.setMethodCallHandler(null)
            actual = null
        }
        audio.unregisterAudioDeviceCallback(cambios)
        ponNoche(false)
    }

    private fun avisa(cuales: Array<out AudioDeviceInfo>) {
        if (cuales.any { it.isSink }) canal.invokeMethod("salida_cambia", salida())
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "salida" -> result.success(salida())
            "sesion" -> result.success(sesionDeAudio())
            "noche" -> result.success(ponNoche(call.arguments == true))
            "modos" -> result.success(modos())
            "modo_activo" -> result.success(
                pantalla()?.mode?.let {
                    "${it.modeId} ${it.physicalWidth}x${it.physicalHeight} hz=${"%.2f".format(java.util.Locale.US, it.refreshRate)}"
                },
            )
            "anota" -> {
                Log.i(call.argument<String>("etiqueta") ?: "RENSI_LIVE", call.argument<String>("linea") ?: "")
                result.success(true)
            }
            "pon_modo" -> {
                ponModo((call.arguments as? Number)?.toInt() ?: 0)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    // --- Sonido ---------------------------------------------------------------

    /**
     * Android no dice por dónde sale el sonido hasta que suena; con varios
     * aparatos conectados se elige el mismo que él: el último que se enchufa a
     * propósito (auriculares, USB, HDMI) antes que los altavoces.
     */
    private fun salida(): Map<String, Any> {
        val aparatos = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        val elegido = aparatos.minByOrNull { PRIORIDAD.indexOf(tipo(it.type)).let { p -> if (p < 0) 99 else p } }
            ?: return mapOf("tipo" to "altavoz", "nombre" to "")
        val tipo = tipo(elegido.type)
        return mapOf(
            "tipo" to tipo,
            // El nombre distingue unos auriculares de otros; en lo demás es el del
            // propio aparato y no aporta nada.
            "nombre" to if (tipo == "bluetooth" || tipo == "usb") elegido.productName.toString() else "",
            "codecs" to CODECS.filter { (_, enc) -> enc in elegido.encodings || directo(enc, 48000, AudioFormat.CHANNEL_OUT_5POINT1) }
                .map { it.first },
            "iec61937" to directo(AudioFormat.ENCODING_IEC61937, 48000, AudioFormat.CHANNEL_OUT_STEREO),
            "canales" to maxCanales(elegido),
        )
    }

    private fun maxCanales(d: AudioDeviceInfo): Int {
        val anunciados = d.channelCounts.maxOrNull() ?: 0
        val directos = when {
            directo(AudioFormat.ENCODING_PCM_16BIT, 48000, AudioFormat.CHANNEL_OUT_7POINT1_SURROUND) -> 8
            directo(AudioFormat.ENCODING_PCM_16BIT, 48000, AudioFormat.CHANNEL_OUT_5POINT1) -> 6
            else -> 2
        }
        return maxOf(anunciados, directos)
    }

    private fun directo(codificacion: Int, frecuencia: Int, canales: Int): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
        return try {
            @Suppress("DEPRECATION")
            AudioTrack.isDirectPlaybackSupported(
                AudioFormat.Builder().setEncoding(codificacion).setSampleRate(frecuencia)
                    .setChannelMask(canales).build(),
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build(),
            )
        } catch (_: RuntimeException) {
            false
        }
    }

    /** Una por proceso: mpv crea su pista con ella y el efecto se engancha ahí. */
    private fun sesionDeAudio(): Int {
        if (sesion == 0) sesion = audio.generateAudioSessionId().coerceAtLeast(0)
        return sesion
    }

    /**
     * Compresor y limitador del sistema sobre la sesión: sube lo bajo y frena lo
     * alto. `false` si el aparato no trae ese efecto (o es anterior a Android 9).
     */
    private fun ponNoche(si: Boolean): Boolean {
        if (!si) {
            noche?.release()
            noche = null
            return true
        }
        if (noche != null) return true
        val id = sesionDeAudio()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P || id == 0) return false
        return try {
            val config = DynamicsProcessing.Config.Builder(
                DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION, 2,
                false, 0, true, 1, false, 0, true,
            ).build()
            config.setMbcBandAllChannelsTo(
                0,
                DynamicsProcessing.MbcBand(
                    true, 20000f, 5f, 250f, 4f, -32f, 8f, -80f, 1f, 0f, 9f,
                ),
            )
            config.setLimiterAllChannelsTo(
                DynamicsProcessing.Limiter(true, true, 0, 1f, 80f, 10f, -3f, 0f),
            )
            val efecto = DynamicsProcessing(0, id, config)
            efecto.enabled = true
            noche = efecto
            true
        } catch (e: RuntimeException) {
            Log.w("RENSI_CINE", "noche no disponible: ${e.javaClass.simpleName}")
            false
        }
    }

    // --- Pantalla ---------------------------------------------------------------

    private fun pantalla(): Display? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) actividad.display
        else @Suppress("DEPRECATION") actividad.windowManager.defaultDisplay

    private fun modos(): Map<String, Any> {
        val p = pantalla() ?: return mapOf("activo" to 0, "modos" to emptyList<Any>())
        return mapOf(
            "activo" to p.mode.modeId,
            "modos" to p.supportedModes.map { m ->
                mapOf<String, Any>(
                    "id" to m.modeId,
                    "ancho" to m.physicalWidth,
                    "alto" to m.physicalHeight,
                    "hz" to m.refreshRate.toDouble(),
                    // A cuáles se pasa desde este sin parpadeo (Android 12).
                    "suaves" to if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        m.alternativeRefreshRates.map { it.toDouble() }
                    } else {
                        emptyList<Double>()
                    },
                )
            },
        )
    }

    /** 0 devuelve la elección al sistema. */
    private fun ponModo(id: Int) {
        val ventana = actividad.window
        val a = ventana.attributes
        if (a.preferredDisplayModeId == id) return
        a.preferredDisplayModeId = id
        ventana.attributes = a
        Log.i("RENSI_CINE", "modo_pantalla=$id")
    }

    companion object {
        private var actual: CineChannel? = null

        const val CANAL = "info.breisner.rensi.iptv/cine"

        private val PRIORIDAD = listOf("bluetooth", "auriculares", "usb", "arc", "optico", "hdmi", "altavoz")

        private val CODECS = listOf(
            "ac3" to AudioFormat.ENCODING_AC3,
            "eac3" to AudioFormat.ENCODING_E_AC3,
            "dts" to AudioFormat.ENCODING_DTS,
        )

        internal fun tipo(tipo: Int): String = when (tipo) {
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, 26 /* TYPE_BLE_HEADSET */, 27 /* TYPE_BLE_SPEAKER */ -> "bluetooth"
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_LINE_ANALOG -> "auriculares"
            AudioDeviceInfo.TYPE_USB_DEVICE, 22 /* TYPE_USB_HEADSET */,
            AudioDeviceInfo.TYPE_USB_ACCESSORY -> "usb"
            AudioDeviceInfo.TYPE_HDMI_ARC, 29 /* TYPE_HDMI_EARC */ -> "arc"
            AudioDeviceInfo.TYPE_LINE_DIGITAL -> "optico"
            AudioDeviceInfo.TYPE_HDMI -> "hdmi"
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "altavoz"
            else -> "otro"
        }
    }
}
