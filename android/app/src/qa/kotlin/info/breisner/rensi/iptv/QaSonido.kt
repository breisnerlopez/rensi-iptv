package info.breisner.rensi.iptv

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.Color
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.AudioTimestamp
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.os.Process
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import info.breisner.rensi.iptv.videoplane.VideoPlaneView
import info.breisner.rensi.iptv.videoplane.muestraDe
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlin.math.PI
import kotlin.math.sin

/**
 * Medida del sonido, solo en la variante QA. Graba lo que la propia app manda al
 * mezclador (captura interna) o un micrófono, y mira a la vez el brillo del
 * vídeo. Las muestras van a Dart por memoria y se tiran: nunca hay un archivo.
 */
object QaSonido {
    private const val HZ = 48000
    @Volatile
    internal var proyeccion: MediaProjection? = null
    internal var alAceptar: ((String?) -> Unit)? = null
    private val principal = Handler(Looper.getMainLooper())

    fun atiende(call: MethodCall, result: MethodChannel.Result, actividad: Activity?) {
        if (call.method == "sonido_ahora") return result.success(System.nanoTime())
        if (actividad == null) return result.error("sin_actividad", null, null)
        if (call.method == "sonido_permiso") return pidePermiso(actividad) { principal.post { result.success(it) } }
        thread(name = "qa-sonido") {
            val r = try {
                Result.success(
                    when (call.method) {
                        "sonido_graba" -> graba(
                            actividad,
                            call.argument<Int>("ms") ?: 4000,
                            call.argument<Boolean>("luz") == true,
                            call.argument<Boolean>("plano") == true,
                        )
                        "sonido_entradas" -> entradas(actividad)
                        "sonido_calibra" -> calibra(actividad)
                        else -> escucha(
                            actividad,
                            call.argument<Int>("id") ?: 0,
                            call.argument<Int>("fuente") ?: MediaRecorder.AudioSource.MIC,
                            call.argument<Boolean>("tono") == true,
                        )
                    },
                )
            } catch (e: Exception) {
                Result.failure(e)
            }
            principal.post {
                r.fold(result::success) { result.error("sonido", "${it.javaClass.simpleName}: ${it.message}", null) }
            }
        }
    }

    // --- Permiso ---------------------------------------------------------------

    /** Devuelve null si ya se puede capturar, o por qué no. */
    private fun pidePermiso(a: Activity, fin: (String?) -> Unit) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return fin("hace falta Android 10")
        if (a.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            return fin("falta RECORD_AUDIO: adb shell pm grant … android.permission.RECORD_AUDIO")
        }
        if (proyeccion != null) return fin(null)
        alAceptar = fin
        try {
            a.startActivity(Intent(a, QaCapturaActivity::class.java))
        } catch (e: RuntimeException) {
            responde("no se pudo pedir: ${e.javaClass.simpleName}")
        }
    }

    internal fun responde(motivo: String?) {
        alAceptar?.invoke(motivo)
        alAceptar = null
    }

    // --- Captura interna --------------------------------------------------------

    private fun graba(a: Activity, ms: Int, luz: Boolean, plano: Boolean): Map<String, Any?> =
        captura(ms, if (luz) Brillo(a, plano) else null)

    @SuppressLint("MissingPermission")
    private fun captura(ms: Int, brillo: Brillo?, alEmpezar: () -> Unit = {}): Map<String, Any?> {
        val p = checkNotNull(proyeccion) { "sin permiso de captura: lanza antes sound-permission" }
        check(Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
        val formato = formato(AudioFormat.CHANNEL_IN_STEREO)
        val rec = AudioRecord.Builder()
            .setAudioFormat(formato)
            .setBufferSizeInBytes(HZ * 4) // 1 s: que un tirón no pierda muestras
            .setAudioPlaybackCaptureConfig(
                AudioPlaybackCaptureConfiguration.Builder(p).addMatchingUid(Process.myUid()).build(),
            ).build()
        return try {
            lee(rec, ms, 2) { brillo?.empieza(); alEmpezar() } + mapOf("luz" to brillo?.acaba())
        } finally {
            brillo?.acaba()
            rec.release()
        }
    }

    private fun formato(canales: Int) = AudioFormat.Builder().setSampleRate(HZ)
        .setEncoding(AudioFormat.ENCODING_PCM_16BIT).setChannelMask(canales).build()

    /** Graba [ms] y dice a qué hora (reloj monótono) entró la primera muestra. */
    private fun lee(rec: AudioRecord, ms: Int, canales: Int, alEmpezar: () -> Unit = {}): Map<String, Any?> {
        check(rec.state == AudioRecord.STATE_INITIALIZED) { "AudioRecord sin iniciar" }
        val datos = ByteArray(HZ / 1000 * ms * 2 * canales)
        var n = 0
        rec.startRecording()
        val t0 = System.nanoTime()
        alEmpezar()
        val ts = AudioTimestamp()
        var inicio = 0L
        val limite = t0 + (ms + 3000) * 1_000_000L
        while (n < datos.size && System.nanoTime() < limite) {
            // Sin bloquear: si la fuente no entrega nada, una lectura normal no volvería.
            val leidos = rec.read(datos, n, minOf(HZ / 50 * 2 * canales, datos.size - n), AudioRecord.READ_NON_BLOCKING)
            if (leidos < 0) break
            n += leidos
            if (leidos == 0) Thread.sleep(5)
            // La marca del final es la más estable.
            if (rec.getTimestamp(ts, AudioTimestamp.TIMEBASE_MONOTONIC) == AudioRecord.SUCCESS && ts.framePosition > 0) {
                inicio = ts.nanoTime - ts.framePosition * 1_000_000_000L / HZ
            }
        }
        val silenciada = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            rec.activeRecordingConfiguration?.isClientSilenced == true
        val desde = rec.routedDevice
        rec.stop()
        return mapOf(
            "pcm" to datos.copyOf(n),
            "hz" to HZ,
            "canales" to canales,
            "inicioNs" to if (inicio != 0L) inicio else t0,
            "relojExacto" to (inicio != 0L),
            "silenciada" to silenciada,
            "desde" to desde?.let { nombreTipo(it.type) },
        )
    }

    /** Brillo medio del vídeo unas 50 veces por segundo, con la hora de cada copia. */
    private class Brillo(private val a: Activity, private val plano: Boolean, private val fija: SurfaceView? = null) {
        private val hilo = HandlerThread("qa-brillo").apply { start() }
        private val h = Handler(hilo.looper)
        private val puntos = ArrayList<Long>()
        @Volatile
        private var sigue = true

        fun empieza() = principal.post {
            val s = fija ?: busca(a.window.decorView, plano) ?: return@post
            h.post { copia(s) }
        }

        private fun copia(s: SurfaceView) {
            if (!sigue) return
            val antes = System.nanoTime()
            muestraDe(s, null, h) { codigo, luma, _ ->
                val despues = System.nanoTime()
                if (codigo == 0) synchronized(puntos) {
                    puntos.add((antes + despues) / 2)
                    puntos.add(luma.toLong())
                }
                if (sigue) h.postDelayed({ copia(s) }, maxOf(0L, 18 - (despues - antes) / 1_000_000))
            }
        }

        fun acaba(): List<Long> {
            sigue = false
            hilo.quitSafely()
            return synchronized(puntos) { puntos.toList() }
        }

        /** El plano, o la superficie de Flutter, que lleva la textura dentro. */
        private fun busca(v: View, plano: Boolean): SurfaceView? {
            if (v is VideoPlaneView) return if (plano) v.superficie else null
            if (v is SurfaceView) return if (plano) null else v
            if (v is ViewGroup) for (i in 0 until v.childCount) busca(v.getChildAt(i), plano)?.let { return it }
            return null
        }
    }

    // --- Calibración ------------------------------------------------------------

    /**
     * Lo que añade el propio método, sin mpv: pitidos de un AudioTrack que dice a
     * qué hora sale cada muestra, y destellos pintados a mano a una hora conocida.
     * Todo pasa por la misma captura y la misma copia de imagen que la medida.
     */
    private fun calibra(a: Activity): Map<String, Any?> {
        val lista = CountDownLatch(1)
        lateinit var vista: SurfaceView
        principal.post {
            vista = SurfaceView(a)
            vista.setZOrderOnTop(true)
            vista.holder.addCallback(object : SurfaceHolder.Callback {
                override fun surfaceCreated(h: SurfaceHolder) = lista.countDown()
                override fun surfaceChanged(h: SurfaceHolder, f: Int, w: Int, alto: Int) {}
                override fun surfaceDestroyed(h: SurfaceHolder) {}
            })
            a.addContentView(vista, ViewGroup.LayoutParams(640, 360))
        }
        try {
            check(lista.await(3, TimeUnit.SECONDS)) { "sin superficie para calibrar" }
            val pintados = ArrayList<Long>()
            val sonados = ArrayList<Long>()
            val datos = HashMap<String, Any?>()
            fun pinta(color: Int): Long {
                val lienzo = vista.holder.lockCanvas() ?: return 0
                lienzo.drawColor(color)
                vista.holder.unlockCanvasAndPost(lienzo)
                return System.nanoTime()
            }
            pinta(Color.BLACK)
            val hilos = ArrayList<Thread>()
            val r = captura(9000, Brillo(a, false, vista)) {
                hilos += thread(name = "qa-calibra-sonido") { pitidos(sonados, datos) }
                hilos += thread(name = "qa-calibra-imagen") {
                    Thread.sleep(700)
                    repeat(7) {
                        val h = pinta(Color.WHITE)
                        if (h != 0L) synchronized(pintados) { pintados.add(h) }
                        Thread.sleep(120)
                        pinta(Color.BLACK)
                        Thread.sleep(880)
                    }
                }
            }
            hilos.forEach { it.join(3000) }
            return r + datos + mapOf(
                "sonados" to synchronized(sonados) { sonados.toList() },
                "pintados" to synchronized(pintados) { pintados.toList() },
            )
        } finally {
            principal.post { (vista.parent as? ViewGroup)?.removeView(vista) }
        }
    }

    /** Siete pitidos de 120 ms, uno por segundo; [horas]: cuándo suena cada uno según Android. */
    private fun pitidos(horas: ArrayList<Long>, datos: HashMap<String, Any?>) {
        val segundos = 8
        val pcm = ByteBuffer.allocateDirect(HZ * segundos * 4).order(ByteOrder.LITTLE_ENDIAN)
        for (i in 0 until HZ * segundos) {
            val dentro = i >= HZ && i % HZ < HZ * 12 / 100
            val v = if (dentro) (sin(2 * PI * 1000 * i / HZ) * 8230).toInt().toShort() else 0
            pcm.putShort(v).putShort(v)
        }
        pcm.flip()
        val t = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build(),
            ).setAudioFormat(formato(AudioFormat.CHANNEL_OUT_STEREO)).build()
        try {
            t.play()
            val ts = AudioTimestamp()
            val ceros = ArrayList<Long>()
            while (pcm.hasRemaining()) {
                t.write(pcm, minOf(pcm.remaining(), HZ / 10 * 4), AudioTrack.WRITE_BLOCKING)
                // Las primeras marcas bailan.
                if (pcm.position() > HZ * 4 * 2 && t.getTimestamp(ts) && ts.framePosition > 0) {
                    ceros.add(ts.nanoTime - ts.framePosition * 1_000_000_000L / HZ)
                }
            }
            Thread.sleep(500)
            datos["marcas"] = ceros.size
            datos["marcasDispersionMs"] = if (ceros.isEmpty()) null else (ceros.max() - ceros.min()) / 1_000_000
            datos["bufferMs"] = t.bufferSizeInFrames * 1000 / HZ
            datos["latenciaDeclaradaMs"] = try {
                AudioTrack::class.java.getMethod("getLatency").invoke(t) as? Int
            } catch (_: ReflectiveOperationException) {
                null
            }
            if (ceros.isNotEmpty()) {
                val cero = ceros.sorted()[ceros.size / 2]
                synchronized(horas) { for (s in 1 until segundos) horas.add(cero + s * 1_000_000_000L) }
            }
        } finally {
            t.release()
        }
    }

    // --- Micrófonos ---------------------------------------------------------------

    private fun entradas(c: Context): List<Map<String, Any?>> =
        (c.getSystemService(Context.AUDIO_SERVICE) as AudioManager)
            .getDevices(AudioManager.GET_DEVICES_INPUTS).map {
                mapOf(
                    "id" to it.id,
                    "tipo" to nombreTipo(it.type),
                    "nombre" to it.productName?.toString(),
                    "canales" to it.channelCounts.toList(),
                    "hz" to it.sampleRates.toList(),
                )
            }

    /**
     * Graba 3 s de la entrada [id] (0 = la que elija Android). Con [tono], la app
     * toca 1 kHz desde el segundo 1 al 2,5 y devuelve a qué hora salió.
     */
    @SuppressLint("MissingPermission")
    private fun escucha(c: Context, id: Int, fuente: Int, tono: Boolean): Map<String, Any?> {
        val audio = c.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val rec = AudioRecord.Builder().setAudioSource(fuente)
            .setAudioFormat(formato(AudioFormat.CHANNEL_IN_MONO)).setBufferSizeInBytes(HZ * 2).build()
        try {
            if (id != 0) {
                audio.getDevices(AudioManager.GET_DEVICES_INPUTS).firstOrNull { it.id == id }
                    ?.let(rec::setPreferredDevice)
            }
            val salida = arrayOf(0L)
            val listo = CountDownLatch(1)
            val grabado = lee(rec, 3000, 1) {
                if (tono) thread(name = "qa-tono") {
                    Thread.sleep(1000)
                    salida[0] = toca()
                    listo.countDown()
                } else {
                    listo.countDown()
                }
            }
            listo.await(4, TimeUnit.SECONDS)
            return grabado + mapOf("tonoNs" to salida[0])
        } finally {
            rec.release()
        }
    }

    /** 1,5 s de 1 kHz a −12 dB. Devuelve cuándo salió la primera muestra, o 0. */
    private fun toca(): Long {
        val n = HZ * 3 / 2
        val pcm = ByteBuffer.allocateDirect(n * 4).order(ByteOrder.LITTLE_ENDIAN)
        for (i in 0 until n) {
            val v = (sin(2 * PI * 1000 * i / HZ) * 8230).toInt().toShort()
            pcm.putShort(v).putShort(v)
        }
        pcm.flip()
        val t = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build(),
            ).setAudioFormat(formato(AudioFormat.CHANNEL_OUT_STEREO)).build()
        try {
            t.play()
            t.write(pcm, n * 4, AudioTrack.WRITE_BLOCKING)
            val ts = AudioTimestamp()
            val vale = t.getTimestamp(ts) && ts.framePosition > 0
            Thread.sleep(300)
            return if (vale) ts.nanoTime - ts.framePosition * 1_000_000_000L / HZ else 0
        } finally {
            t.release()
        }
    }

    private fun nombreTipo(t: Int) = when (t) {
        AudioDeviceInfo.TYPE_BUILTIN_MIC -> "micro_integrado"
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "bluetooth_sco"
        26 -> "bluetooth_ble"
        AudioDeviceInfo.TYPE_USB_DEVICE, 22 -> "usb"
        AudioDeviceInfo.TYPE_WIRED_HEADSET -> "auricular_cable"
        AudioDeviceInfo.TYPE_REMOTE_SUBMIX -> "captura_interna"
        AudioDeviceInfo.TYPE_TV_TUNER -> "sintonizador"
        AudioDeviceInfo.TYPE_HDMI, AudioDeviceInfo.TYPE_HDMI_ARC -> "hdmi"
        AudioDeviceInfo.TYPE_FM_TUNER -> "radio"
        AudioDeviceInfo.TYPE_BUS -> "bus"
        AudioDeviceInfo.TYPE_IP -> "ip"
        AudioDeviceInfo.TYPE_TELEPHONY -> "telefonia"
        else -> "tipo_$t"
    }
}

/** Pide la captura a Android. Con `appops set … PROJECT_MEDIA allow` no pregunta. */
class QaCapturaActivity : Activity() {
    override fun onCreate(estado: Bundle?) {
        super.onCreate(estado)
        if (estado != null) return
        try {
            val m = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
            @Suppress("DEPRECATION")
            startActivityForResult(m.createScreenCaptureIntent(), 1)
        } catch (e: RuntimeException) {
            QaSonido.responde("esta TV no trae la captura: ${e.javaClass.simpleName}")
            finish()
        }
    }

    @Deprecated("La API nueva exige androidx.activity")
    override fun onActivityResult(peticion: Int, codigo: Int, datos: Intent?) {
        if (codigo == RESULT_OK && datos != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(
                Intent(this, QaCapturaService::class.java).putExtra("codigo", codigo).putExtra("datos", datos),
            )
        } else {
            QaSonido.responde("captura no concedida")
        }
        finish()
    }
}

/** Android exige un servicio en primer plano mientras dure la captura. */
class QaCapturaService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, id: Int): Int {
        if (intent == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return START_NOT_STICKY
        try {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel("qa_sonido", "QA", NotificationManager.IMPORTANCE_LOW),
            )
            startForeground(
                4801,
                Notification.Builder(this, "qa_sonido").setContentTitle("QA: midiendo el sonido")
                    .setSmallIcon(android.R.drawable.ic_btn_speak_now).build(),
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION,
            )
            @Suppress("DEPRECATION")
            val datos = intent.getParcelableExtra<Intent>("datos")!!
            val p = getSystemService(MediaProjectionManager::class.java)
                .getMediaProjection(intent.getIntExtra("codigo", 0), datos)!!
            p.registerCallback(
                object : MediaProjection.Callback() {
                    override fun onStop() {
                        QaSonido.proyeccion = null
                        stopSelf()
                    }
                },
                Handler(Looper.getMainLooper()),
            )
            QaSonido.proyeccion = p
            QaSonido.responde(null)
        } catch (e: RuntimeException) {
            QaSonido.responde("captura rechazada: ${e.javaClass.simpleName}")
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        QaSonido.proyeccion?.stop()
        super.onDestroy()
    }
}
