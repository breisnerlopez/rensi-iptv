package info.breisner.rensi.iptv.update

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.util.Log
import java.io.File

/** The last times the system saw this app's process end, and why (Android 11+). */
object ExitReasons {
    fun read(context: Context): List<Map<String, Any?>> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return emptyList()
        val manager = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        return manager.getHistoricalProcessExitReasons(context.packageName, 0, 16)
            // Only the app itself: a WebView or plugin helper process is not a crash.
            .filter { it.processName == context.packageName }
            .map {
                mapOf(
                    "reason" to it.reason,
                    "time" to it.timestamp,
                    "status" to it.status,
                    "importance" to it.importance,
                    "pss" to it.pss * 1024L,
                    "description" to it.description,
                    "trace" to if (it.reason == ApplicationExitInfo.REASON_ANR) anr(it) else null,
                )
            }
    }

    /** Main-thread part of an ANR trace: the rest is hundreds of kilobytes. */
    private fun anr(info: ApplicationExitInfo): String? = try {
        info.traceInputStream?.bufferedReader()?.use { reader ->
            reader.lineSequence()
                .dropWhile { !it.startsWith("\"main\"") }
                .takeWhile { it.isNotBlank() }
                .take(40)
                .joinToString("\n")
                .ifEmpty { null }
        }
    } catch (_: Throwable) {
        null
    }
}

/** Writes an uncaught Java/Kotlin exception to disk before the process dies. */
object CrashRecorder {
    private var installed = false

    private fun file(context: Context) = File(context.filesDir, "rensi_native_crash.txt")

    @Synchronized
    fun install(context: Context) {
        if (installed) return
        installed = true
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            try {
                file(context).writeText(
                    "${System.currentTimeMillis()}\n${thread.name}\n" +
                        Log.getStackTraceString(error).take(8000),
                )
            } catch (_: Throwable) {
            }
            previous?.uncaughtException(thread, error)
        }
    }

    /** The recorded crash, once. */
    fun take(context: Context): String? {
        val file = file(context)
        if (!file.isFile) return null
        return file.readText().also { file.delete() }
    }
}
