package info.breisner.rensi.iptv.player

import android.app.Activity
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Resources
import android.graphics.drawable.Icon
import android.media.AudioManager
import android.os.Build
import android.provider.Settings
import android.view.InputDevice
import android.view.WindowManager
import androidx.annotation.RequiresApi
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

/** Lado Android de lib/widgets/player/mobile/touch_device.dart. */
class TouchPlayerPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private var activity: Activity? = null
    private lateinit var context: Context
    private var listening = false

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            channel?.invokeMethod("pipAction", intent.getStringExtra(WHAT) ?: return)
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        if (listening) context.unregisterReceiver(receiver)
        listening = false
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    override fun onDetachedFromActivity() {
        activity = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getBrightness" -> result.success(brightness())
            "setBrightness" -> {
                (call.arguments as? Double)?.let(::setBrightness)
                result.success(null)
            }
            "getVolume" -> result.success(volume())
            "setVolume" -> {
                (call.arguments as? Double)?.let(::setVolume)
                result.success(null)
            }
            "hasTouchscreen" -> result.success(hasTouchscreen())
            "pipControls" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) pipControls(call)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** El de la ventana; si no se ha tocado, el del sistema. */
    private fun brightness(): Double {
        val own = activity?.window?.attributes?.screenBrightness ?: -1f
        if (own >= 0f) return own.toDouble()
        val system = Settings.System.getInt(
            context.contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128,
        )
        return BrightnessScale.fraction(system, brightnessMax())
    }

    private fun brightnessMax(): Int = try {
        val res = Resources.getSystem()
        val id = res.getIdentifier("config_screenBrightnessSettingMaximum", "integer", "android")
        if (id == 0) 255 else res.getInteger(id)
    } catch (_: Resources.NotFoundException) {
        255
    }

    /**
     * Una pantalla táctil de verdad conectada. Las cajas de TV que no se declaran
     * como tales suelen anunciar la función táctil sin tener ninguna.
     */
    private fun hasTouchscreen(): Boolean = InputDevice.getDeviceIds().any { id ->
        InputDevice.getDevice(id)?.supportsSource(InputDevice.SOURCE_TOUCHSCREEN) == true
    }

    /** Solo esta ventana: no necesita permisos. Negativo = el del sistema. */
    private fun setBrightness(value: Double) {
        val window = activity?.window ?: return
        window.attributes = window.attributes.apply {
            screenBrightness = if (value < 0) {
                WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
            } else {
                value.toFloat().coerceIn(0.01f, 1f)
            }
        }
    }

    private val audio get() = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager

    private fun volume(): Double {
        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
        return audio.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / max
    }

    private fun setVolume(value: Double) {
        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        try {
            audio.setStreamVolume(
                AudioManager.STREAM_MUSIC, (value * max).roundToInt().coerceIn(0, max), 0,
            )
        } catch (_: SecurityException) {
            // «No molestar» puede prohibirlo.
        }
    }

    /**
     * Botones de la ventana flotante. Android solo cambia lo que se le da: la
     * proporción que puso MainActivity se conserva.
     */
    @RequiresApi(Build.VERSION_CODES.O)
    private fun pipControls(call: MethodCall) {
        val activity = activity ?: return
        if (!listening) {
            ContextCompat.registerReceiver(
                context, receiver, IntentFilter(ACTION), ContextCompat.RECEIVER_NOT_EXPORTED,
            )
            listening = true
        }
        val playing = call.argument<Boolean>("playing") == true
        val toggle = button(
            0, "toggle", call.argument("toggle"),
            if (playing) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
        )
        val actions = if (call.argument<Boolean>("seekable") == true) {
            listOf(
                button(1, "back", call.argument("back"), android.R.drawable.ic_media_rew),
                toggle,
                button(2, "forward", call.argument("forward"), android.R.drawable.ic_media_ff),
            )
        } else {
            listOf(toggle)
        }
        try {
            activity.setPictureInPictureParams(
                PictureInPictureParams.Builder().setActions(actions).build(),
            )
        } catch (_: IllegalStateException) {
            // El aparato no la admite.
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun button(code: Int, what: String, label: String?, icon: Int): RemoteAction {
        val intent = Intent(ACTION).setPackage(context.packageName).putExtra(WHAT, what)
        val pending = PendingIntent.getBroadcast(
            context, code, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val text = label ?: what
        return RemoteAction(Icon.createWithResource(context, icon), text, text, pending)
    }

    private companion object {
        const val CHANNEL = "info.breisner.rensi.iptv/touch_player"
        const val ACTION = "info.breisner.rensi.iptv.PIP_ACTION"
        const val WHAT = "what"
    }
}
