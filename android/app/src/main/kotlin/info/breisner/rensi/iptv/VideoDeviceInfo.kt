package info.breisner.rensi.iptv

import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.os.Build
import android.util.Log

/**
 * Hardware facts Dart uses to pick the video decoder (some SoCs only decode
 * correctly to a Surface). Only gathers data: the rule lives in
 * lib/utils/video_decoder_policy.dart.
 */
object VideoDeviceInfo {
    private const val TAG = "RENSI_NATIVE"

    /** Enumerating codecs can take a while on slow boxes: never on the UI thread. */
    fun read(isTelevision: Boolean, onDone: (Map<String, Any?>) -> Unit) {
        Thread {
            val hasSoc = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
            val decoders = videoDecoders()
            val info = mapOf(
                "isTelevision" to isTelevision,
                "sdk" to Build.VERSION.SDK_INT,
                "hardware" to Build.HARDWARE,
                "board" to Build.BOARD,
                "platform" to systemProperty("ro.board.platform"),
                "socManufacturer" to if (hasSoc) Build.SOC_MANUFACTURER else "",
                "socModel" to if (hasSoc) Build.SOC_MODEL else "",
                "abis" to Build.SUPPORTED_ABIS.toList(),
                "decoders" to decoders,
            )
            Log.i(TAG, "deviceInfo $info")
            onDone(info)
        }.start()
    }

    /** One "name|mime|1" per video decoder and type; 1 = hardware. */
    private fun videoDecoders(): List<String> = try {
        MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            .filter { !it.isEncoder }
            .flatMap { codec ->
                codec.supportedTypes
                    .filter { it.startsWith("video/", ignoreCase = true) }
                    .map { "${codec.name}|${it.lowercase()}|${if (isHardware(codec)) 1 else 0}" }
            }
    } catch (e: Throwable) {
        Log.w(TAG, "deviceInfo: codec list unavailable", e)
        emptyList()
    }

    private fun isHardware(codec: MediaCodecInfo): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) return !codec.isSoftwareOnly
        val name = codec.name.lowercase()
        return !name.startsWith("omx.google.") && !name.startsWith("c2.android.")
    }

    // SystemProperties is a hidden API: "" when reflection is blocked.
    internal fun systemProperty(name: String): String = try {
        Class.forName("android.os.SystemProperties")
            .getMethod("get", String::class.java)
            .invoke(null, name) as? String ?: ""
    } catch (_: Throwable) {
        ""
    }
}
