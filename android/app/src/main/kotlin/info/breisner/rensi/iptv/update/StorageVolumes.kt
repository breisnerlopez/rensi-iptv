package info.breisner.rensi.iptv.update

import android.content.Context
import android.os.Build
import android.os.Environment
import android.os.storage.StorageManager
import java.io.File

/**
 * Where the app can keep big files without asking for any permission: its own
 * folders on every mounted volume (`getExternalCacheDirs` / `getExternalFilesDirs`).
 *
 * Only volumes that are NOT the app's own storage are listed:
 *  - removable drives (USB, SD) mounted read-write;
 *  - the shared storage, when it lives on a different volume than the app
 *    (an adopted drive the data was migrated to).
 *
 * `internalAdopted` tells that the app itself was moved to an adopted volume:
 * its "internal" storage already is that drive.
 */
object StorageVolumes {
    fun read(context: Context): Map<String, Any?> {
        val manager = context.getSystemService(StorageManager::class.java)
        val caches = context.externalCacheDirs ?: emptyArray()
        val files = context.getExternalFilesDirs(null) ?: emptyArray()
        val ownUuid = uuidOf(manager, context.cacheDir)
        val volumes = mutableListOf<Map<String, Any?>>()
        for ((index, cache) in caches.withIndex()) {
            if (cache == null) continue
            try {
                if (Environment.getExternalStorageState(cache) != Environment.MEDIA_MOUNTED) continue
                val volume = manager?.getStorageVolume(cache)
                val removable = volume?.isRemovable ?: Environment.isExternalStorageRemovable(cache)
                val emulated = volume?.isEmulated ?: Environment.isExternalStorageEmulated(cache)
                val uuid: String? = if (removable && !emulated) {
                    volume?.uuid ?: nameUnderStorage(cache)
                } else {
                    // Shared storage: only worth listing if it is another volume.
                    val here = uuidOf(manager, cache)
                    if (here == null || ownUuid == null || here == ownUuid) null else here
                }
                if (uuid.isNullOrEmpty()) continue
                volumes += mapOf(
                    "uuid" to uuid,
                    "label" to volume?.getDescription(context),
                    "cache" to cache.absolutePath,
                    "files" to files.getOrNull(index)?.takeIf { sameVolume(it, cache) }?.absolutePath,
                    "removable" to removable,
                )
            } catch (_: Throwable) {
                // A volume that is going away: skip it.
            }
        }
        return mapOf(
            "internalAdopted" to internalAdopted(context),
            "volumes" to volumes,
        )
    }

    private fun internalAdopted(context: Context): Boolean = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.applicationInfo.storageUuid != StorageManager.UUID_DEFAULT
        } else {
            context.dataDir.absolutePath.startsWith("/mnt/expand/")
        }
    } catch (_: Throwable) {
        false
    }

    private fun uuidOf(manager: StorageManager?, file: File): String? = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager?.getUuidForPath(file)?.toString()
        } else {
            null
        }
    } catch (_: Throwable) {
        null
    }

    // /storage/1A2B-3C4D/Android/data/… -> 1A2B-3C4D
    private fun nameUnderStorage(file: File): String? {
        val parts = file.absolutePath.split('/')
        if (parts.size < 3 || parts[1] != "storage") return null
        return parts[2].takeIf { it != "emulated" && it != "self" }
    }

    private fun sameVolume(a: File, b: File): Boolean =
        a.absolutePath.split('/').take(3) == b.absolutePath.split('/').take(3)
}
