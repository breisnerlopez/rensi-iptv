package info.breisner.rensi.iptv.videoplane

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Test

class MediaTekTvTest {
    @Test
    fun `la misma tabla que Dart`() {
        val filas = File("../../test/fixtures/mediatek_tv.txt").readLines().filter { it.isNotBlank() && !it.startsWith("#") }
        assertEquals(11, filas.size)
        for (fila in filas) {
            val c = fila.split("|")
            assertEquals(fila, c[0] == "si", MediaTekTv.es(c[1], c[2], c[3], c[4], c[5]))
        }
    }

    @Test
    fun `el ajuste manda y en automatico decide el chip`() {
        for (mtk in listOf(true, false)) {
            assertEquals(true, MediaTekTv.quierePlano("plano") { mtk })
            assertEquals(false, MediaTekTv.quierePlano("textura") { mtk })
            for (v in listOf(null, "auto", "otra", 3)) assertEquals(mtk, MediaTekTv.quierePlano(v) { mtk })
        }
    }
}
