package info.breisner.rensi.iptv.recording

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import com.ryanheise.audioservice.AudioService
import com.ryanheise.audioservice.AudioServicePlugin
import info.breisner.rensi.iptv.R
import io.flutter.embedding.engine.FlutterEngineCache

/**
 * Mantiene vivo el proceso mientras se graba un canal con otra app delante o
 * la pantalla apagada. NO graba: eso lo hace el relevo en su aislado de Dart
 * (lib/playback/live_relay). Sin motor de Flutter no hay grabación, así que el
 * servicio nunca se queda solo: se para si el motor se suelta, si se cierra la
 * tarea, si Dart deja de dar señales o al llegar al tope.
 *
 * El motor es el compartido de audio_service, que se destruye cuando su
 * servicio (AudioService) se queda sin nadie enlazado, es decir, poco después
 * de destruirse la actividad. Mientras se graba, este servicio se enlaza a
 * aquel: así salir con ATRÁS no corta la grabación.
 *
 * Tipo mediaPlayback: la guía oficial lo señala para «Digital Video Recording
 * (DVR) functionality on Android TV», no pide nada en ejecución y no tiene
 * tope de horas (dataSync se corta a las 6 h desde Android 15).
 * https://developer.android.com/develop/background-work/services/fgs/service-types#media
 *
 * El aviso nunca lleva el nombre del canal ni del programa.
 */
class RecordingService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var startedAt = 0L
    private var lastBeat = 0L
    private var texts: Intent? = null
    // Este servicio llegó a ponerse en primer plano y aún no ha terminado.
    private var live = false
    // Lo paró Dart (no es una protección perdida).
    private var byDart = false
    private var engineHeld = false
    private val engineHold = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, service: IBinder?) {}
        override fun onServiceDisconnected(name: ComponentName?) {}
    }

    private val watchdog = object : Runnable {
        override fun run() {
            val now = SystemClock.elapsedRealtime()
            when {
                now - startedAt >= MAX_RUN_MS -> {
                    Log.w(TAG, "recording service: cap")
                    requestStop()
                }
                now - lastBeat >= SILENCE_MS -> {
                    // Dart no responde: no queda nadie que lleve la grabación.
                    Log.w(TAG, "recording service: silent")
                    finish()
                }
                else -> handler.postDelayed(this, WATCH_MS)
            }
        }
    }

    private val giveUp = Runnable { finish() }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action
        val now = SystemClock.elapsedRealtime()
        if (action == ACTION_STOP) {
            // Llega por startService: no obliga a ponerse en primer plano.
            byDart = true
            finish()
            return START_NOT_STICKY
        }
        if (!live) {
            if (action != ACTION_START) {
                // Un «Parar» o un latido sin servicio en marcha: nada que hacer.
                stopSelf()
                return START_NOT_STICKY
            }
            // Siempre antes de cualquier parada: si llegó por
            // startForegroundService, Android cierra la app si no se intenta.
            val ok = foreground(intent)
            if (!ok) {
                listener?.onStarted(false)
                stopSelf()
                return START_NOT_STICKY
            }
            live = true
            running = true
            // El tope cuenta lo que lleva la grabación, no este arranque: un
            // rearranque no lo pone a cero.
            startedAt = now - seconds(intent) * 1000L
            lastBeat = now
            texts = intent
            holdCpu()
            holdEngine()
            handler.postDelayed(watchdog, WATCH_MS)
            listener?.onStarted(true)
            return START_NOT_STICKY
        }
        when (action) {
            ACTION_START, ACTION_UPDATE -> {
                lastBeat = now
                texts = intent
                notify(intent)
                if (action == ACTION_START) listener?.onStarted(true)
            }
            ACTION_BEAT -> lastBeat = now
            ACTION_STOP_REQUEST -> requestStop()
        }
        // Sin motor de Flutter no hay nada que reanudar.
        return START_NOT_STICKY
    }

    private fun seconds(intent: Intent?): Long =
        (intent?.getLongExtra(EXTRA_SECONDS, 0L) ?: 0L).coerceAtLeast(0L)

    /** Pide a Dart que pare; si no lo hace a tiempo (o no está), se para solo. */
    private fun requestStop() {
        handler.removeCallbacks(watchdog)
        val to = listener
        if (to == null) {
            finish()
            return
        }
        try {
            to.onStopRequested()
        } catch (_: Throwable) {
        }
        handler.removeCallbacks(giveUp)
        handler.postDelayed(giveUp, STOP_GRACE_MS)
    }

    private fun finish() {
        end()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Throwable) {
        }
        stopSelf()
    }

    /** Suelta todo, una sola vez, y avisa si la protección se pierde sin pedirlo Dart. */
    private fun end() {
        handler.removeCallbacksAndMessages(null)
        releaseCpu()
        releaseEngine()
        if (!live) return
        live = false
        running = false
        if (!byDart) {
            try {
                listener?.onLost()
            } catch (_: Throwable) {
            }
        }
    }

    override fun onDestroy() {
        // También cuando lo para el sistema: tarea quitada, «Detener» del gestor.
        end()
        super.onDestroy()
    }

    /** Android 15+: por si el sistema le pusiera un tope a este tipo. */
    override fun onTimeout(startId: Int, fgsType: Int) {
        Log.w(TAG, "recording service: timeout")
        try {
            listener?.onStopRequested()
        } catch (_: Throwable) {
        }
        finish()
    }

    /**
     * Con la pantalla del teléfono apagada el procesador se duerme aunque haya
     * servicio y el wifi baja de rendimiento: el relevo dejaría de leer o
     * perdería trozos. Solo mientras dura el servicio; el del procesador, con
     * caducidad por si algo fallara al soltarlo.
     */
    private fun holdCpu() {
        try {
            val power = getSystemService(PowerManager::class.java) ?: return
            val left = (MAX_RUN_MS - (SystemClock.elapsedRealtime() - startedAt))
                .coerceIn(WATCH_MS, MAX_RUN_MS)
            wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "rensi:recording").apply {
                setReferenceCounted(false)
                acquire(left + WATCH_MS)
            }
        } catch (e: Exception) {
            Log.w(TAG, "recording wakelock: ${e.javaClass.simpleName}")
        }
        try {
            val wifi = applicationContext.getSystemService(WifiManager::class.java) ?: return
            @Suppress("DEPRECATION")
            wifiLock = wifi.createWifiLock(
                WifiManager.WIFI_MODE_FULL_HIGH_PERF, "rensi:recording",
            ).apply {
                setReferenceCounted(false)
                acquire()
            }
        } catch (e: Exception) {
            Log.w(TAG, "recording wifilock: ${e.javaClass.simpleName}")
        }
    }

    private fun releaseCpu() {
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (_: Throwable) {
        }
        wakeLock = null
        try {
            wifiLock?.let { if (it.isHeld) it.release() }
        } catch (_: Throwable) {
        }
        wifiLock = null
    }

    /**
     * Mantiene vivo el motor compartido aunque la actividad se destruya: basta
     * con estar enlazado a AudioService (ver la cabecera). Solo si el motor ya
     * existe: crear AudioService sin él arrancaría otro Dart.
     */
    private fun holdEngine() {
        if (engineHeld) return
        try {
            val id = AudioServicePlugin.getFlutterEngineId()
            if (!FlutterEngineCache.getInstance().contains(id)) return
            // Por clase: si audio_service la renombra, esto deja de compilar.
            // Si cambia de versión, volver a leer cómo destruye su motor
            // (test/services/recording_engine_hold_test.dart lo recuerda).
            val audio = Intent(this, AudioService::class.java)
                .setAction("android.media.browse.MediaBrowserService")
            engineHeld = bindService(audio, engineHold, Context.BIND_AUTO_CREATE)
            if (!engineHeld) unbindQuietly()
        } catch (e: Exception) {
            Log.w(TAG, "recording engine hold: ${e.javaClass.simpleName}")
        }
    }

    private fun releaseEngine() {
        if (!engineHeld) return
        engineHeld = false
        unbindQuietly()
    }

    private fun unbindQuietly() {
        try {
            unbindService(engineHold)
        } catch (_: Throwable) {
        }
    }

    private fun foreground(intent: Intent?): Boolean = try {
        val notification = notification(intent)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        true
    } catch (e: Exception) {
        // Android 12+ lo rechaza con la app detrás. Se graba igual con Rensi
        // delante.
        Log.w(TAG, "recording service: ${e.javaClass.simpleName}")
        false
    }

    private fun notify(intent: Intent?) {
        try {
            getSystemService(NotificationManager::class.java)
                ?.notify(NOTIFICATION_ID, notification(intent))
        } catch (e: Exception) {
            Log.w(TAG, "recording notice: ${e.javaClass.simpleName}")
        }
    }

    private fun notification(intent: Intent?): Notification {
        val from = intent ?: texts
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                from?.getStringExtra(EXTRA_CHANNEL) ?: "Rensi",
                NotificationManager.IMPORTANCE_LOW,
            )
            channel.description = from?.getStringExtra(EXTRA_CHANNEL_DESC)
            channel.setShowBadge(false)
            getSystemService(NotificationManager::class.java)
                .createNotificationChannel(channel)
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val open = packageManager.getLeanbackLaunchIntentForPackage(packageName)
            ?: packageManager.getLaunchIntentForPackage(packageName)
        if (open != null) {
            builder.setContentIntent(
                PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE),
            )
        }
        val stop = PendingIntent.getService(
            this,
            1,
            intent(this, ACTION_STOP_REQUEST),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        @Suppress("DEPRECATION")
        builder.addAction(
            Notification.Action.Builder(
                null as android.graphics.drawable.Icon?,
                from?.getStringExtra(EXTRA_STOP) ?: "Stop",
                stop,
            ).build(),
        )
        val seconds = seconds(from)
        builder
            .setSmallIcon(R.drawable.ic_stat_rensi)
            .setContentTitle(from?.getStringExtra(EXTRA_TITLE) ?: "Rensi")
            .setContentText(from?.getStringExtra(EXTRA_TEXT))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            // El sistema lleva el reloj: no hace falta refrescar cada segundo.
            .setShowWhen(true)
            .setWhen(System.currentTimeMillis() - seconds * 1000L)
            .setUsesChronometer(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // Sin esto Android 12+ tarda 10 s en enseñarlo.
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return builder.build()
    }

    interface Listener {
        /** «Parar» del aviso, o el tope. */
        fun onStopRequested()

        /** Respuesta a un START: el servicio está (o no) en primer plano. */
        fun onStarted(ok: Boolean)

        /** El servicio terminó sin que Dart lo pidiera. */
        fun onLost()
    }

    companion object {
        private const val TAG = "RENSI_NATIVE"
        private const val CHANNEL_ID = "rensi_recording"
        const val NOTIFICATION_ID = 0x5247 // 'RG'

        const val ACTION_START = "info.breisner.rensi.iptv.recording.START"
        const val ACTION_UPDATE = "info.breisner.rensi.iptv.recording.UPDATE"
        const val ACTION_BEAT = "info.breisner.rensi.iptv.recording.BEAT"
        const val ACTION_STOP = "info.breisner.rensi.iptv.recording.STOP"
        const val ACTION_STOP_REQUEST = "info.breisner.rensi.iptv.recording.STOP_REQUEST"

        const val EXTRA_TITLE = "title"
        const val EXTRA_TEXT = "text"
        const val EXTRA_STOP = "stop"
        const val EXTRA_CHANNEL = "channel"
        const val EXTRA_CHANNEL_DESC = "channelDescription"
        const val EXTRA_SECONDS = "seconds"

        /** Tope de seguridad: ninguna grabación mantiene el proceso más que esto. */
        const val MAX_RUN_MS = 12L * 60 * 60 * 1000
        /** Sin señales de Dart durante este tiempo, se da por muerto. */
        const val SILENCE_MS = 3L * 60 * 1000
        private const val WATCH_MS = 30_000L
        /** Lo que se espera a que Dart pare tras pulsar «Parar». */
        private const val STOP_GRACE_MS = 15_000L

        /** El servicio está en primer plano ahora mismo. */
        @Volatile
        var running = false
            private set

        /** Lo pone el plugin mientras hay motor de Flutter. Hilo principal. */
        @Volatile
        var listener: Listener? = null

        fun intent(context: Context, action: String) =
            Intent(context, RecordingService::class.java).setAction(action)
    }
}
