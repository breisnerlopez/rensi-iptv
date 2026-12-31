package info.breisner.rensi.iptv.input

import android.os.Build
import android.util.Log
import android.view.InputDevice
import android.view.KeyEvent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Raw remote-control keys for Dart (lib/input/remote_key_capture.dart).
 *
 * Flutter's own KeyEvent already carries every key that reaches the activity,
 * but without the Android scan code, repeat count or long-press flag, which is
 * what a "which button is this?" screen has to show. While Dart asks for it
 * ("Probar mando", "Press the button"), every event is reported here as well.
 *
 * It only observes: [onKeyEvent] never consumes anything. Who handles the key is
 * decided in Dart. Keys the system keeps for itself (Home, microphone, the app
 * buttons on many TVs) never get to dispatchKeyEvent and cannot be seen.
 */
class RemoteKeyChannel(messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "info.breisner.rensi.iptv/rawkeys")
    private var active = false

    // An event no widget used is re-dispatched by Flutter through the activity:
    // the same press would be reported twice.
    private var lastTime = -1L
    private var lastCode = -1
    private var lastScan = -1
    private var lastAction = -1
    private var lastRepeat = -1

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "setActive" -> {
                    active = call.arguments as? Boolean ?: false
                    result.success(true)
                }
                "deviceInfo" -> result.success(
                    deviceInfo(call.argument<List<Int>>("codes") ?: emptyList()),
                )
                "log" -> {
                    // Collected over adb: logcat -s RENSI_KEYS
                    Log.i(TAG, call.arguments as? String ?: "")
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun onKeyEvent(event: KeyEvent) {
        if (!active) return
        if (event.action != KeyEvent.ACTION_DOWN && event.action != KeyEvent.ACTION_UP) return
        if (event.eventTime == lastTime && event.keyCode == lastCode &&
            event.scanCode == lastScan && event.action == lastAction &&
            event.repeatCount == lastRepeat
        ) {
            return
        }
        lastTime = event.eventTime
        lastCode = event.keyCode
        lastScan = event.scanCode
        lastAction = event.action
        lastRepeat = event.repeatCount
        channel.invokeMethod(
            "onKey",
            mapOf(
                "keyCode" to event.keyCode,
                "scanCode" to event.scanCode,
                "down" to (event.action == KeyEvent.ACTION_DOWN),
                "repeatCount" to event.repeatCount,
                "longPress" to event.isLongPress,
                "name" to KeyEvent.keyCodeToString(event.keyCode),
                "device" to (event.device?.name ?: ""),
            ),
        )
    }

    /** The TV model, the connected remotes and which [codes] they can send. */
    private fun deviceInfo(codes: List<Int>): Map<String, Any> {
        val remotes = InputDevice.getDeviceIds().toList()
            .mapNotNull { InputDevice.getDevice(it) }
            .filter { !it.isVirtual && it.supportsSource(InputDevice.SOURCE_DPAD) }
        val declared = mutableSetOf<Int>()
        if (codes.isNotEmpty()) {
            val asked = codes.toIntArray()
            for (remote in remotes) {
                remote.hasKeys(*asked).forEachIndexed { i, has ->
                    if (has) declared.add(asked[i])
                }
            }
        }
        return mapOf(
            "model" to "${Build.MANUFACTURER} ${Build.MODEL}".trim(),
            "remotes" to remotes.map { it.name }.distinct(),
            "declared" to declared.toList(),
        )
    }

    private companion object {
        const val TAG = "RENSI_KEYS"
    }
}
