package info.breisner.rensi.iptv

import android.app.UiModeManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.system.Os
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Is this device a television?
 *
 * audio_service starts Dart while it creates the engine, before
 * configureFlutterEngine registers any channel. A single question asked from
 * main() could therefore go unanswered on a slow start (the first one after a
 * reboot), leaving the whole session with the phone UI. So the answer is also
 * left in the process environment before the engine exists: Dart reads it
 * synchronously, with nothing to race against.
 */
object TvDevice {
    private const val TAG = "RENSI_NATIVE"
    private const val ENV = "RENSI_TV"
    private const val CHANNEL = "info.breisner.rensi.iptv/tv"

    private fun source(context: Context): String? {
        val ui = context.getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
        val pm = context.packageManager
        return when {
            ui?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION -> "ui_mode"
            pm.hasSystemFeature(PackageManager.FEATURE_LEANBACK) -> "leanback"
            pm.hasSystemFeature("android.hardware.type.television") -> "television"
            else -> null
        }
    }

    fun isTelevision(context: Context): Boolean = source(context) != null

    /** Call before the Flutter engine is created. */
    fun publish(context: Context) {
        try {
            val source = source(context)
            Os.setenv(ENV, if (source != null) "1" else "0", true)
            Log.i(TAG, "tv=${source != null} fuente=${source ?: "ninguna"}")
        } catch (e: Exception) {
            // Dart falls back to the channel.
            Log.w(TAG, "tv=? fuente=error ${e.javaClass.simpleName}")
        }
    }

    /**
     * Tells Dart, whenever an activity attaches. Covers an engine that was
     * started without one (media button) and could not ask. Flutter keeps the
     * message until Dart listens.
     */
    fun push(context: Context, messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).invokeMethod("onTelevision", isTelevision(context))
    }
}
