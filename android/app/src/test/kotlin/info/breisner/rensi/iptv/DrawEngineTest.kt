package info.breisner.rensi.iptv

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DrawEngineTest {
    @Test
    fun `Skia solo en una TV MediaTek`() {
        assertTrue(DrawEngine.usesSkia(null, television = true) { true })
        assertFalse(DrawEngine.usesSkia(null, television = true) { false })
        assertFalse(DrawEngine.usesSkia(null, television = false) { true })
    }

    @Test
    fun `forzado en QA manda`() {
        assertTrue(DrawEngine.usesSkia("skia", television = false) { false })
        assertFalse(DrawEngine.usesSkia("impeller", television = true) { true })
        assertTrue(DrawEngine.usesSkia("auto", television = true) { true })
    }
}
