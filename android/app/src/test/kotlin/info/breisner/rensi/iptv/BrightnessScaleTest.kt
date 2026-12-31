package info.breisner.rensi.iptv

import info.breisner.rensi.iptv.player.BrightnessScale
import org.junit.Assert.assertEquals
import org.junit.Test

class BrightnessScaleTest {
    @Test fun escalaNormal() = assertEquals(0.5, BrightnessScale.fraction(128, 255), 0.01)
    @Test fun escalaDeclarada() = assertEquals(0.5, BrightnessScale.fraction(1024, 2047), 0.01)
    @Test fun escalaDeclaradaMayor() = assertEquals(0.25, BrightnessScale.fraction(1024, 4095), 0.01)
    @Test fun mayorQueElTopeDeclarado() = assertEquals(0.98, BrightnessScale.fraction(2000, 255), 0.01)
    @Test fun topeInvalido() = assertEquals(1.0, BrightnessScale.fraction(255, 0), 0.0)
}
