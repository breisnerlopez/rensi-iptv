package info.breisner.rensi.iptv.update

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.util.concurrent.Executors

/**
 * Diagnostics and self-update bridge (Dart: lib/diagnostics/system_bridge.dart).
 *
 * A FlutterPlugin so it receives the activity, its new intents and its
 * lifecycle by itself: MainActivity only adds it to the engine. Nothing here
 * talks to the network; it reads facts from this device and hands an already
 * downloaded and verified APK to the system installer.
 */
class RensiSystemPlugin :
    FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler,
    PluginRegistry.NewIntentListener {

    companion object {
        const val TAG = "RENSI_NATIVE"
        private const val CHANNEL = "info.breisner.rensi.iptv/system"
    }

    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private lateinit var context: Context
    private var channel: MethodChannel? = null
    private var binding: ActivityPluginBinding? = null
    private var pendingLink: String? = null
    private var installer: ApkInstaller? = null

    private val activity: Activity? get() = binding?.activity

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        CrashRecorder.install(context)
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler(this@RensiSystemPlugin)
        }
        installer = ApkInstaller(context) { status, message ->
            main.post {
                channel?.invokeMethod(
                    "onInstallStatus",
                    mapOf("status" to status, "message" to message),
                )
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        installer?.dispose()
        installer = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "takeUpdateLink" -> {
                result.success(pendingLink)
                pendingLink = null
            }
            "deviceReport" -> background(result) {
                DeviceReport(context).read(activity)
            }
            "exitReasons" -> background(result) { ExitReasons.read(context) }
            "takeCrash" -> background(result) { CrashRecorder.take(context) }
            "nativeLog" -> background(result) { DeviceReport(context).nativeLog() }
            "exportTargets" -> background(result) { ReportFiles.targets(context) }
            "saveReport" -> background(result) {
                ReportFiles.save(
                    context,
                    call.argument<String>("target") ?: "downloads",
                    call.argument<String>("name") ?: "rensi.txt",
                    call.argument<ByteArray>("bytes") ?: ByteArray(0),
                )
            }
            "freeBytes" -> background(result) {
                android.os.StatFs(call.arguments as String).availableBytes
            }
            "storage" -> background(result) { StorageVolumes.read(context) }
            "verifyApk" -> background(result) {
                ApkVerifier.verify(context, call.arguments as String)
            }
            "canInstall" -> result.success(installer?.canInstall() ?: false)
            "openInstallPermission" ->
                result.success(installer?.openPermission(activity) ?: false)
            "installApk" -> background(result) {
                installer?.install(call.arguments as String)
            }
            else -> result.notImplemented()
        }
    }

    // Only the class name travels in an error: messages can carry paths.
    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        worker.execute {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (t: Throwable) {
                Log.w(TAG, "system: ${t.javaClass.simpleName}")
                main.post { result.error("system", t.javaClass.simpleName, null) }
            }
        }
    }

    // --- rensi://update?tag=… -------------------------------------------------

    private fun updateLinkOf(intent: Intent?): String? {
        val data = intent?.data ?: return null
        if (intent.action != Intent.ACTION_VIEW) return null
        if (data.scheme != "rensi" || data.host != "update") return null
        // Reopened from Recents: the old intent comes back, the user did not ask.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
        return data.toString()
    }

    override fun onNewIntent(intent: Intent): Boolean {
        val link = updateLinkOf(intent) ?: return false
        pendingLink = link
        channel?.invokeMethod("onUpdateLink", null)
        return true
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addOnNewIntentListener(this)
        updateLinkOf(binding.activity.intent)?.let { pendingLink = it }
    }

    override fun onDetachedFromActivity() {
        binding?.removeOnNewIntentListener(this)
        binding = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        // Same intent as before: only the listener has to be registered again.
        this.binding = binding
        binding.addOnNewIntentListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
}
