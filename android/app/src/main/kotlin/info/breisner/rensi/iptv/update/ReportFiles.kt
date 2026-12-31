package info.breisner.rensi.iptv.update

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.os.storage.StorageManager
import java.io.File
import java.io.IOException

/** Where a diagnostics report can be saved without asking for storage permission. */
object ReportFiles {
    fun targets(context: Context): List<Map<String, Any?>> {
        val storage = context.getSystemService(Context.STORAGE_SERVICE) as StorageManager
        val removable = context.getExternalFilesDirs(null).filterNotNull()
            .filter {
                try {
                    Environment.isExternalStorageRemovable(it) &&
                        Environment.getExternalStorageState(it) == Environment.MEDIA_MOUNTED
                } catch (_: IllegalArgumentException) {
                    false
                }
            }
            .map {
                val label = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    storage.getStorageVolume(it)?.getDescription(context)
                } else {
                    null
                }
                mapOf("id" to it.path, "kind" to "usb", "label" to label)
            }
        return listOf(mapOf("id" to "downloads", "kind" to "downloads", "label" to null)) +
            removable
    }

    /** Returns the path as the user will see it in a file manager. */
    fun save(context: Context, target: String, name: String, bytes: ByteArray): String {
        if (target == "downloads") return toDownloads(context, name, bytes)
        // Only a folder we offered ourselves, never an arbitrary path from Dart.
        val dir = context.getExternalFilesDirs(null).filterNotNull()
            .firstOrNull { it.path == target } ?: throw IOException("target")
        return File(dir, name).apply { writeBytes(bytes) }.path
    }

    private fun toDownloads(context: Context, name: String, bytes: ByteArray): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            val dir = context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
                ?: context.filesDir
            return File(dir, name).apply { writeBytes(bytes) }.path
        }
        val resolver = context.contentResolver
        val uri = resolver.insert(
            MediaStore.Downloads.EXTERNAL_CONTENT_URI,
            ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, "text/plain")
                put(MediaStore.Downloads.IS_PENDING, 1)
            },
        ) ?: throw IOException("downloads")
        resolver.openOutputStream(uri)?.use { it.write(bytes) } ?: throw IOException("stream")
        resolver.update(
            uri, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null,
        )
        return "${Environment.DIRECTORY_DOWNLOADS}/$name"
    }
}
