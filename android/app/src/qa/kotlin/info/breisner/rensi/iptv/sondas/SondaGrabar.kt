package info.breisner.rensi.iptv.sondas

import android.app.Activity
import android.app.Application
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.ryanheise.audioservice.AudioServicePlugin
import info.breisner.rensi.iptv.MainActivity
import info.breisner.rensi.iptv.recording.RecordingService
import io.flutter.embedding.engine.FlutterEngineCache

/**
 * Solo en la app QA. Comprueba lo que promete RecordingService.holdEngine: que
 * con la actividad destruida el motor de Flutter sigue vivo mientras se graba
 * y se libera al parar. No toca nada: mira y lo escribe.
 *
 *   adb logcat -s RENSI_QA_GRABAR
 *   RENSI_QA_GRABAR motor=vivo servicio=si actividad=no   ← tras ATRÁS grabando
 *   RENSI_QA_GRABAR motor=libre servicio=no actividad=no  ← tras parar
 *
 * Escribe al destruirse la actividad y después solo cuando algo cambia.
 */
object SondaGrabar : Application.ActivityLifecycleCallbacks {
    private const val TAG = "RENSI_QA_GRABAR"
    private const val EVERY_MS = 2_000L
    // audio_service tarda un instante en soltar su servicio y el motor.
    private const val SETTLE_MS = 3_000L

    private val handler = Handler(Looper.getMainLooper())
    private var activities = 0
    private var last = ""

    private val look = object : Runnable {
        override fun run() {
            val engine = FlutterEngineCache.getInstance()
                .contains(AudioServicePlugin.getFlutterEngineId())
            val line = "motor=${if (engine) "vivo" else "libre"} " +
                "servicio=${if (RecordingService.running) "si" else "no"} " +
                "actividad=${if (activities > 0) "si" else "no"}"
            if (line != last) {
                last = line
                Log.i(TAG, line)
            }
            // Con actividad no hay nada que vigilar; sin motor, tampoco.
            if (activities == 0 && engine) handler.postDelayed(this, EVERY_MS)
        }
    }

    override fun onActivityCreated(activity: Activity, state: Bundle?) {
        if (activity !is MainActivity) return
        activities++
        handler.removeCallbacks(look)
        if (last.isNotEmpty()) look.run()
    }

    override fun onActivityDestroyed(activity: Activity) {
        if (activity !is MainActivity) return
        activities = (activities - 1).coerceAtLeast(0)
        if (activities > 0) return
        last = ""
        handler.removeCallbacks(look)
        handler.postDelayed(look, SETTLE_MS)
    }

    override fun onActivityStarted(activity: Activity) {}
    override fun onActivityResumed(activity: Activity) {}
    override fun onActivityPaused(activity: Activity) {}
    override fun onActivityStopped(activity: Activity) {}
    override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) {}
}
