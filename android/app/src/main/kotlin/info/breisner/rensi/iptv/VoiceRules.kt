package info.breisner.rensi.iptv

import android.speech.SpeechRecognizer

/** Lo que decide [VoiceListener], sin Android de por medio. */
class VoiceRules {
    /** El dictado en curso, o 0. Sigue en curso mientras espera para reintentar. */
    var session = 0
        private set
    var locale: String? = null
        private set
    private var busyTries = 0
    private var heardReady = false

    fun begin(id: Int, language: String?) {
        session = id
        locale = language?.takeIf { it.isNotBlank() }
        busyTries = 0
        heardReady = false
    }

    fun ready() {
        heardReady = true
    }

    fun end() {
        session = 0
    }

    /** Milisegundos hasta otro intento, o null si [error] es definitivo. */
    fun retryAfter(error: Int): Long? {
        if (session == 0 || heardReady) return null
        if (error in NO_LANGUAGE && locale != null) {
            locale = null // el idioma por defecto del servicio
            return 0
        }
        if (error in STILL_BUSY && busyTries < BUSY_WAITS.size) return BUSY_WAITS[busyTries++]
        return null
    }

    companion object {
        // El servicio aún suelta el dictado anterior, o el suyo propio.
        private val BUSY_WAITS = longArrayOf(300, 700, 1500)
        private val STILL_BUSY = setOf(
            SpeechRecognizer.ERROR_RECOGNIZER_BUSY,
            SpeechRecognizer.ERROR_CLIENT,
            10, // ERROR_TOO_MANY_REQUESTS (API 31)
            11, // ERROR_SERVER_DISCONNECTED (API 31)
        )

        // ERROR_LANGUAGE_NOT_SUPPORTED y ERROR_LANGUAGE_UNAVAILABLE (API 31).
        private val NO_LANGUAGE = setOf(12, 13)

        fun codeOf(error: Int): String = when (error) {
            SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "no_match"
            SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "network"
            else -> "failed"
        }

        /**
         * Tras una negativa, ¿Android dejará de preguntar? Lo dice que ya no haya
         * que explicar nada cuando antes sí, o que conteste sin enseñar el aviso.
         * Cerrar el aviso con ATRÁS no cuenta: se puede volver a pedir.
         */
        fun declinedForGood(
            answered: Boolean,
            couldExplain: Boolean,
            canExplain: Boolean,
            tookMs: Long,
        ): Boolean = answered && !canExplain && (couldExplain || tookMs < SEEN_MS)

        private const val SEEN_MS = 400L
    }
}
