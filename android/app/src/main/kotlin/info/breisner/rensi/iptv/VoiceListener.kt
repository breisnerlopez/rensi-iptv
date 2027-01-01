package info.breisner.rensi.iptv

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Dictado dentro de Buscar: el servicio de voz del aparato escucha y devuelve las
 * palabras según se dicen, sin otra pantalla delante.
 *
 * El micrófono lo abre ese servicio. Aquí solo llega texto: `onBufferReceived`,
 * la única vía por la que podría llegar sonido, se ignora.
 *
 * Un reconocedor por dictado, que se destruye al acabar: reutilizarlo es lo que
 * deja muchos aparatos en ERROR_RECOGNIZER_BUSY a la segunda vez.
 */
class VoiceListener(private val activity: Activity, private val channel: MethodChannel) {
    private val main = Handler(Looper.getMainLooper())
    private var recognizer: SpeechRecognizer? = null
    private val rules = VoiceRules()
    private var pendingPermission: MethodChannel.Result? = null
    private var explainedBefore = false
    private var askedAt = 0L

    /** Falso si la llamada no es de las suyas. */
    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "listenState" -> result.success(state())
            "askMicrophone" -> ask(result)
            "startListening" -> {
                release()
                rules.begin(call.argument<Int>("session") ?: 0, call.argument<String>("locale"))
                open()
                result.success(null)
            }
            "stopListening" -> {
                try {
                    recognizer?.stopListening()
                } catch (_: Exception) {
                }
                result.success(null)
            }
            "cancelListening" -> {
                rules.end()
                release()
                result.success(null)
            }
            else -> return false
        }
        return true
    }

    /**
     * none · sin servicio de voz; granted; ask · se puede pedir, también tras una
     * negativa; denied · Android ya no lo pregunta.
     */
    private fun state(): String {
        if (!SpeechRecognizer.isRecognitionAvailable(activity)) return "none"
        if (granted()) {
            remember(false)
            return "granted"
        }
        return if (prefs().getBoolean(DECLINED, false) && !canExplain()) "denied" else "ask"
    }

    /** Ya dijo que no una vez y Android deja volver a preguntar. */
    private fun canExplain() =
        activity.shouldShowRequestPermissionRationale(Manifest.permission.RECORD_AUDIO)

    private fun remember(declined: Boolean) {
        if (prefs().getBoolean(DECLINED, false) != declined) {
            prefs().edit().putBoolean(DECLINED, declined).apply()
        }
    }

    private fun granted() =
        activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED

    private fun prefs() = activity.getSharedPreferences("voice", Context.MODE_PRIVATE)

    private fun ask(result: MethodChannel.Result) {
        if (granted()) return result.success(true)
        if (pendingPermission != null) return result.success(false)
        pendingPermission = result
        explainedBefore = canExplain()
        askedAt = SystemClock.elapsedRealtime()
        try {
            activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST)
        } catch (_: Exception) {
            pendingPermission = null
            result.success(false)
        }
    }

    fun onPermissionsResult(requestCode: Int, results: IntArray) {
        if (requestCode != REQUEST) return
        val pending = pendingPermission ?: return
        pendingPermission = null
        val ok = results.firstOrNull() == PackageManager.PERMISSION_GRANTED
        remember(
            !ok && VoiceRules.declinedForGood(
                answered = results.isNotEmpty(),
                couldExplain = explainedBefore,
                canExplain = canExplain(),
                tookMs = SystemClock.elapsedRealtime() - askedAt,
            ),
        )
        pending.success(ok)
    }

    /** Abre el micrófono para el dictado en curso de [rules]. */
    private fun open() {
        val id = rules.session
        val made = try {
            SpeechRecognizer.createSpeechRecognizer(activity)
        } catch (_: Exception) {
            rules.end()
            return send(id, "error", code = "failed")
        }
        recognizer = made
        made.setRecognitionListener(object : RecognitionListener {
            private fun live() = recognizer === made

            override fun onReadyForSpeech(params: Bundle?) {
                if (!live()) return
                rules.ready()
                send(id, "ready")
            }

            override fun onBeginningOfSpeech() {
                if (live()) send(id, "speech")
            }

            override fun onPartialResults(partial: Bundle?) {
                val text = textOf(partial)
                if (live() && text != null) send(id, "partial", text)
            }

            override fun onEndOfSpeech() {
                if (live()) send(id, "end")
            }

            override fun onResults(results: Bundle?) {
                if (!live()) return
                rules.end()
                release()
                send(id, "final", textOf(results))
            }

            override fun onError(error: Int) {
                if (!live()) return
                release()
                val wait = rules.retryAfter(error)
                if (wait == null) {
                    rules.end()
                    send(id, "error", code = VoiceRules.codeOf(error))
                    return
                }
                main.postDelayed({
                    if (rules.session == id && recognizer == null) open()
                }, wait)
            }

            override fun onRmsChanged(rmsdB: Float) {}
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEvent(eventType: Int, params: Bundle?) {}
        })
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
            )
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, activity.packageName)
            rules.locale?.let { putExtra(RecognizerIntent.EXTRA_LANGUAGE, it) }
        }
        try {
            made.startListening(intent)
        } catch (_: Exception) {
            rules.end()
            release()
            send(id, "error", code = "failed")
        }
    }

    /** Suelta el micrófono. Lo que llegue después de ese reconocedor no cuenta. */
    private fun release() {
        val old = recognizer ?: return
        recognizer = null
        try {
            old.cancel()
        } catch (_: Exception) {
        }
        try {
            old.destroy()
        } catch (_: Exception) {
        }
    }

    /** La app deja de verse: no se escucha por detrás. */
    fun onStop() {
        val id = rules.session
        if (id == 0) return
        rules.end()
        release()
        send(id, "error", code = "stopped")
    }

    fun onDestroy() {
        onStop()
        pendingPermission?.let {
            pendingPermission = null
            try {
                it.success(false)
            } catch (_: Exception) {
            }
        }
    }

    private fun send(id: Int, type: String, text: String? = null, code: String? = null) {
        channel.invokeMethod(
            "listening",
            mapOf("session" to id, "type" to type, "text" to text, "code" to code),
        )
    }

    private fun textOf(results: Bundle?): String? =
        results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
            ?.firstOrNull { !it.isNullOrBlank() }

    private companion object {
        const val REQUEST = 0x564D // 'VM'
        const val DECLINED = "microphone_declined"
    }
}
