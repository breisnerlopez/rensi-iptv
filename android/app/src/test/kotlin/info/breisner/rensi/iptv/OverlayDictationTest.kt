package info.breisner.rensi.iptv

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class OverlayDictationTest {
    private val below = Any()
    private val above = Any()

    @Test
    fun `a search received by another instance ends the dictation, once`() {
        val dictation = OverlayDictation<String>()
        for (n in 1..10) {
            var closedBy: Any? = null
            assertTrue(dictation.begin(below, "voz $n") { closedBy = it })
            val held = dictation.claim()!!
            held.close(above)
            assertEquals("voz $n", held.result)
            assertSame(above, closedBy)
            // The overlay's own late result, and a second search, find nobody.
            assertNull(dictation.take(below))
            assertNull(dictation.claim())
        }
    }

    @Test
    fun `its own result ends it, and a later search is just a search`() {
        val dictation = OverlayDictation<String>()
        dictation.begin(below, "voz") {}
        assertNull(dictation.take(above))
        assertEquals("voz", dictation.take(below))
        assertNull(dictation.claim())
    }

    @Test
    fun `only one at a time`() {
        val dictation = OverlayDictation<String>()
        assertTrue(dictation.begin(below, "una") {})
        assertFalse(dictation.begin(above, "otra") {})
        assertEquals("una", dictation.take(below))
        assertTrue(dictation.begin(above, "otra") {})
    }

    @Test
    fun `the same text by the other way is an echo, once and only for a while`() {
        val dictation = OverlayDictation<String>()
        // Result first, then Google's search intent with the same words.
        dictation.answered("Dune", 1_000)
        assertTrue(dictation.echoes(" dune ", 1_500))
        assertFalse(dictation.echoes("dune", 1_600))
        // Another text is a search of its own, and so is the same one much later.
        dictation.answered("Dune", 2_000)
        assertFalse(dictation.echoes("Alien", 2_100))
        dictation.answered("Dune", 3_000)
        assertFalse(dictation.echoes("Dune", 3_001 + OverlayDictation.ECHO_WINDOW_MS))
        // Nothing answered: nothing to echo.
        assertFalse(OverlayDictation<String>().echoes("Dune", 0))
    }

    @Test
    fun `BACK is repeated by who took over a dictation, also when re-created`() {
        assertTrue(OverlayDictation.repeatsBack(true, false, true))
        assertTrue(OverlayDictation.repeatsBack(false, true, true))
        assertFalse(OverlayDictation.repeatsBack(false, false, true))
        assertFalse(OverlayDictation.repeatsBack(true, true, false))
    }
}
