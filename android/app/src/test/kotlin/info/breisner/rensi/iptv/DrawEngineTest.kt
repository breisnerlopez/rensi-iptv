package info.breisner.rensi.iptv

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DrawEngineTest {
    private fun skia(forced: Any?, tv: Boolean, chosen: Boolean, mediaTek: Boolean) =
        DrawEngine.usesSkia(forced, tv, chosen) { mediaTek }

    @Test
    fun `si se elige, Skia solo en una TV MediaTek`() {
        assertTrue(skia(null, tv = true, chosen = true, mediaTek = true))
        assertFalse(skia(null, tv = true, chosen = true, mediaTek = false))
        assertFalse(skia(null, tv = false, chosen = true, mediaTek = true))
        assertFalse(skia(null, tv = true, chosen = false, mediaTek = true))
    }

    @Test
    fun `en QA manda la preferencia`() {
        assertTrue(skia("skia", tv = false, chosen = false, mediaTek = false))
        assertFalse(skia("impeller", tv = true, chosen = true, mediaTek = true))
        assertTrue(skia("auto", tv = true, chosen = false, mediaTek = true))
        assertFalse(skia("auto", tv = true, chosen = false, mediaTek = false))
    }
}
