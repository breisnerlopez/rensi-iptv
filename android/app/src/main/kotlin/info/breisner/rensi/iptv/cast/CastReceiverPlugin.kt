package info.breisner.rensi.iptv.cast

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import info.breisner.rensi.iptv.MainActivity
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Android side of lib/services/cast/cast_receiver_background.dart. */
class CastReceiverPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var context: Context
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler(this@CastReceiverPlugin)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        context.stopService(CastReceiverService.intent(context))
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "keepAlive" -> result.success(keepAlive(call))
            "release" -> {
                context.stopService(CastReceiverService.intent(context))
                result.success(null)
            }
            "canOpen" -> result.success(canOpen())
            "open" -> result.success(open())
            "askOpen" -> result.success(askOpen())
            else -> result.notImplemented()
        }
    }

    private fun keepAlive(call: MethodCall): Boolean {
        val intent = CastReceiverService.intent(context)
        for (key in listOf(
            CastReceiverService.EXTRA_TITLE,
            CastReceiverService.EXTRA_TEXT,
            CastReceiverService.EXTRA_CHANNEL,
            CastReceiverService.EXTRA_CHANNEL_DESC,
        )) {
            intent.putExtra(key, call.argument<String>(key))
        }
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
            true
        } catch (e: Exception) {
            // Android 12+ refuses to start it from the background.
            Log.w(TAG, "receiver service: ${e.javaClass.simpleName}")
            false
        }
    }

    /** Android 10+ only lets an app in the background open its screen with this. */
    private fun canOpen(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || Settings.canDrawOverlays(context)

    private fun open(): Boolean {
        if (!canOpen()) return false
        return try {
            wakeScreen()
            context.startActivity(
                Intent(context, MainActivity::class.java)
                    .setAction(Intent.ACTION_MAIN)
                    .addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_REORDER_TO_FRONT,
                    ),
            )
            true
        } catch (e: Exception) {
            Log.w(TAG, "open from cast: ${e.javaClass.simpleName}")
            false
        }
    }

    private fun wakeScreen() {
        val power = context.getSystemService(PowerManager::class.java)
        if (power.isInteractive) return
        @Suppress("DEPRECATION")
        power.newWakeLock(
            PowerManager.SCREEN_BRIGHT_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP,
            "rensi:cast",
        ).acquire(5_000)
    }

    private fun askOpen(): Boolean {
        val uri = Uri.parse("package:${context.packageName}")
        for (intent in listOf(
            Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, uri),
            Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION),
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, uri),
        )) {
            try {
                context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return true
            } catch (_: Exception) {
                // Some TVs ship without that screen: try the next one.
            }
        }
        return false
    }

    private companion object {
        const val TAG = "RENSI_NATIVE"
        const val CHANNEL = "info.breisner.rensi.iptv/castreceiver"
    }
}
