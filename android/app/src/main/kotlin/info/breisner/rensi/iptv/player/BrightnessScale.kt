package info.breisner.rensi.iptv.player

/** El ajuste de brillo del sistema, de 0 a 1. */
object BrightnessScale {
    /**
     * [max] es el tope que declara el aparato: 255 en casi todos, pero algunos
     * usan 1023, 2047 o 4095. Un valor mayor que él delata que no lo declara bien.
     */
    fun fraction(value: Int, max: Int): Double {
        val top = if (max > 0) max else 255
        val real = if (value <= top) top else TOPS.firstOrNull { value <= it } ?: value
        return (value.toDouble() / real).coerceIn(0.0, 1.0)
    }

    private val TOPS = listOf(255, 1023, 2047, 4095, 8191)
}
