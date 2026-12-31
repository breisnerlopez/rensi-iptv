package info.breisner.rensi.iptv.update

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.hardware.display.DisplayManager
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Process
import android.os.StatFs
import android.view.Display
import java.util.concurrent.TimeUnit

/** Facts about this device for the diagnostics screen. Never leaves the device by itself. */
class DeviceReport(private val context: Context) {

    fun read(activity: Activity?): Map<String, Any?> = mapOf(
        "manufacturer" to Build.MANUFACTURER,
        "model" to Build.MODEL,
        "device" to Build.DEVICE,
        "board" to Build.BOARD,
        "hardware" to Build.HARDWARE,
        "platform" to systemProperty("ro.board.platform"),
        "soc" to if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            "${Build.SOC_MANUFACTURER} ${Build.SOC_MODEL}"
        } else {
            ""
        },
        "release" to Build.VERSION.RELEASE,
        "sdk" to Build.VERSION.SDK_INT,
        "securityPatch" to Build.VERSION.SECURITY_PATCH,
        "abis" to Build.SUPPORTED_ABIS.toList(),
        "process64" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && Process.is64Bit()),
        "cores" to Runtime.getRuntime().availableProcessors(),
        "memory" to orEmpty { memory() },
        "display" to orEmpty { display(activity) },
        "audioOutputs" to (safe { audioOutputs() } ?: emptyList<String>()),
        "codecs" to (safe { codecs() } ?: emptyList<Any>()),
        "network" to orEmpty { network() },
        "storage" to orEmpty { storage() },
        "app" to orEmpty { app() },
    )

    private fun <T> safe(read: () -> T): T? = try {
        read()
    } catch (_: Throwable) {
        null
    }

    private fun orEmpty(read: () -> Map<String, Any?>): Map<String, Any?> =
        safe(read) ?: emptyMap()

    private fun memory(): Map<String, Any?> {
        val manager = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val info = ActivityManager.MemoryInfo().also(manager::getMemoryInfo)
        val own = android.os.Debug.MemoryInfo().also(android.os.Debug::getMemoryInfo)
        return mapOf(
            "total" to info.totalMem,
            "available" to info.availMem,
            "low" to info.lowMemory,
            "lowRamDevice" to manager.isLowRamDevice,
            "appPss" to own.totalPss * 1024L,
            "heapLimit" to manager.memoryClass * 1024L * 1024L,
        )
    }

    @Suppress("DEPRECATION")
    private fun display(activity: Activity?): Map<String, Any?> {
        val display = activity?.windowManager?.defaultDisplay
            ?: (context.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager)
                .getDisplay(Display.DEFAULT_DISPLAY)
        val metrics = context.resources.displayMetrics
        val out = mutableMapOf<String, Any?>(
            "name" to display.name,
            "uiWidth" to metrics.widthPixels,
            "uiHeight" to metrics.heightPixels,
            "densityDpi" to metrics.densityDpi,
            "refresh" to display.refreshRate.toDouble(),
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            out["mode"] = mode(display.mode)
            out["modes"] = display.supportedModes.map(::mode)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            out["hdr"] = display.hdrCapabilities?.supportedHdrTypes.orEmpty2().map {
                when (it) {
                    Display.HdrCapabilities.HDR_TYPE_DOLBY_VISION -> "Dolby Vision"
                    Display.HdrCapabilities.HDR_TYPE_HDR10 -> "HDR10"
                    Display.HdrCapabilities.HDR_TYPE_HLG -> "HLG"
                    4 -> "HDR10+"
                    else -> "HDR $it"
                }
            }
        }
        return out
    }

    private fun IntArray?.orEmpty2(): List<Int> = this?.toList() ?: emptyList()

    private fun mode(m: Display.Mode): Map<String, Any?> = mapOf(
        "w" to m.physicalWidth,
        "h" to m.physicalHeight,
        "hz" to m.refreshRate.toDouble(),
    )

    private fun audioOutputs(): List<String> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return emptyList()
        val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        return audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map {
            val kind = when (it.type) {
                AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "speaker"
                AudioDeviceInfo.TYPE_HDMI -> "HDMI"
                AudioDeviceInfo.TYPE_HDMI_ARC -> "HDMI ARC"
                29 -> "HDMI eARC"
                AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> "Bluetooth"
                AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_WIRED_HEADSET ->
                    "headphones"
                AudioDeviceInfo.TYPE_LINE_DIGITAL -> "S/PDIF"
                AudioDeviceInfo.TYPE_USB_DEVICE, 22 -> "USB"
                else -> "type ${it.type}"
            }
            val channels = it.channelCounts.maxOrNull()
            if (channels == null) kind else "$kind (${channels}ch)"
        }.distinct()
    }

    /** One entry per video/audio decoder and format. */
    private fun codecs(): List<Map<String, Any?>> =
        MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            .filter { !it.isEncoder }
            .flatMap { codec ->
                codec.supportedTypes.map { type ->
                    val video = safe { codec.getCapabilitiesForType(type).videoCapabilities }
                    mapOf(
                        "name" to codec.name,
                        "mime" to type.lowercase(),
                        "hardware" to isHardware(codec),
                        "maxW" to video?.supportedWidths?.upper,
                        "maxH" to video?.supportedHeights?.upper,
                    )
                }
            }

    private fun isHardware(codec: MediaCodecInfo): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) return !codec.isSoftwareOnly
        val name = codec.name.lowercase()
        return !name.startsWith("omx.google.") && !name.startsWith("c2.android.")
    }

    private fun network(): Map<String, Any?> {
        val manager =
            context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return emptyMap()
        val caps = manager.getNetworkCapabilities(manager.activeNetwork)
            ?: return mapOf("transport" to "none")
        return mapOf(
            "transport" to when {
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "mobile"
                else -> "other"
            },
            "vpn" to caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN),
            "validated" to caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED),
            "linkDownKbps" to caps.linkDownstreamBandwidthKbps,
        )
    }

    private fun storage(): Map<String, Any?> {
        val stat = StatFs(context.filesDir.path)
        return mapOf("free" to stat.availableBytes, "total" to stat.totalBytes)
    }

    private fun app(): Map<String, Any?> {
        val pm = context.packageManager
        val info = pm.getPackageInfo(context.packageName, ApkVerifier.flags())
        val installer = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            pm.getInstallSourceInfo(context.packageName).installingPackageName
        } else {
            @Suppress("DEPRECATION")
            pm.getInstallerPackageName(context.packageName)
        }
        return mapOf(
            "package" to context.packageName,
            "versionName" to info.versionName,
            "versionCode" to ApkVerifier.codeOf(info),
            "firstInstall" to info.firstInstallTime,
            "lastUpdate" to info.lastUpdateTime,
            "installer" to installer,
            "signature" to ApkVerifier.signers(info).firstOrNull()?.take(16),
        )
    }

    /** What this app wrote to logcat under RENSI_NATIVE (needs no permission). */
    fun nativeLog(): String {
        val process = ProcessBuilder(
            "logcat", "-d", "-v", "time", "-t", "300", "-s", "${RensiSystemPlugin.TAG}:V",
        ).redirectErrorStream(true).start()
        val text = process.inputStream.bufferedReader().use { it.readText() }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            process.waitFor(2, TimeUnit.SECONDS)
        }
        return text.takeLast(64 * 1024)
    }

    // SystemProperties is a hidden API: "" when reflection is blocked.
    private fun systemProperty(name: String): String = try {
        Class.forName("android.os.SystemProperties")
            .getMethod("get", String::class.java)
            .invoke(null, name) as? String ?: ""
    } catch (_: Throwable) {
        ""
    }
}
