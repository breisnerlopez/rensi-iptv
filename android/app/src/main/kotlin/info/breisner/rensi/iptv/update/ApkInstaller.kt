package info.breisner.rensi.iptv.update

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Log
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import java.io.File

/** Own subclass so its manifest entry never clashes with a plugin's provider. */
class UpdateFileProvider : FileProvider()

/**
 * Hands an APK to the system installer, which always asks the user.
 *
 * PackageInstaller first: unlike a plain VIEW intent it reports why a package
 * was refused. Boxes whose firmware breaks sessions fall back to the classic
 * intent through [UpdateFileProvider].
 */
class ApkInstaller(
    private val context: Context,
    private val onStatus: (status: String, message: String?) -> Unit,
) {
    private val action = "${context.packageName}.INSTALL_STATUS"

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context, intent: Intent) = handle(intent)
    }

    init {
        ContextCompat.registerReceiver(
            context, receiver, IntentFilter(action), ContextCompat.RECEIVER_NOT_EXPORTED,
        )
    }

    fun dispose() {
        try {
            context.unregisterReceiver(receiver)
        } catch (_: IllegalArgumentException) {
        }
    }

    fun canInstall(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            context.packageManager.canRequestPackageInstalls()

    /** Opens "install unknown apps" for this app, or the closest screen the TV has. */
    fun openPermission(activity: Activity?): Boolean {
        val candidates = mutableListOf<Intent>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val own = Uri.parse("package:${context.packageName}")
            candidates += Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, own)
            candidates += Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES)
        }
        candidates += Intent(Settings.ACTION_SECURITY_SETTINGS)
        candidates += Intent(Settings.ACTION_SETTINGS)
        for (intent in candidates) {
            try {
                start(activity ?: context, intent)
                return true
            } catch (_: Throwable) {
                // Not present in this firmware: try the next one.
            }
        }
        return false
    }

    /** "session" or "intent", the way it was handed over. */
    fun install(path: String): String {
        val apk = File(path)
        require(apk.isFile)
        // Whatever Dart checked before: never hand over anything but this app,
        // signed with this key. The intent route below has no such guard.
        if (!ApkVerifier.isUpdateOfThisApp(context, path)) {
            apk.delete()
            throw SecurityException("apk")
        }
        return try {
            openSession(apk)
            "session"
        } catch (t: Throwable) {
            Log.w(RensiSystemPlugin.TAG, "installer session: ${t.javaClass.simpleName}")
            openIntent(apk)
            "intent"
        }
    }

    private fun openSession(apk: File) {
        val installer = context.packageManager.packageInstaller
        // Leftovers of earlier attempts hold a full copy of the APK each.
        installer.mySessions.forEach {
            try {
                installer.abandonSession(it.sessionId)
            } catch (_: Throwable) {
            }
        }
        val params =
            PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(context.packageName)
        params.setSize(apk.length())
        val id = installer.createSession(params)
        try {
            installer.openSession(id).use { session ->
                session.openWrite("rensi.apk", 0, apk.length()).use { out ->
                    apk.inputStream().use { it.copyTo(out, 256 * 1024) }
                    session.fsync(out)
                }
                var flags = PendingIntent.FLAG_UPDATE_CURRENT
                // The installer fills in the extras: the intent must be mutable.
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    flags = flags or PendingIntent.FLAG_MUTABLE
                }
                val callback = PendingIntent.getBroadcast(
                    context, id, Intent(action).setPackage(context.packageName), flags,
                )
                session.commit(callback.intentSender)
            }
        } catch (t: Throwable) {
            installer.abandonSession(id)
            throw t
        }
    }

    private fun openIntent(apk: File) {
        val uri = FileProvider.getUriForFile(
            context, "${context.packageName}.rensi_update", apk,
        )
        start(
            context,
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
        )
    }

    private fun handle(intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, -1)
        val message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            @Suppress("DEPRECATION")
            val confirm = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
            try {
                start(context, confirm ?: throw IllegalStateException())
                onStatus("confirming", null)
            } catch (t: Throwable) {
                onStatus("failure", t.javaClass.simpleName)
            }
            return
        }
        Log.i(RensiSystemPlugin.TAG, "installer status=$status $message")
        onStatus(
            when (status) {
                PackageInstaller.STATUS_SUCCESS -> "success"
                PackageInstaller.STATUS_FAILURE_ABORTED -> "aborted"
                PackageInstaller.STATUS_FAILURE_BLOCKED -> "blocked"
                PackageInstaller.STATUS_FAILURE_CONFLICT -> "conflict"
                PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> "incompatible"
                PackageInstaller.STATUS_FAILURE_INVALID -> "invalid"
                PackageInstaller.STATUS_FAILURE_STORAGE -> "storage"
                else -> "failure"
            },
            message,
        )
    }

    private fun start(from: Context, intent: Intent) {
        if (from !is Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        from.startActivity(intent)
    }
}
