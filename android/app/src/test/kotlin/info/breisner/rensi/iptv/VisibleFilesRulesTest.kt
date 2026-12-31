package info.breisner.rensi.iptv

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VisibleFilesRulesTest {
    @Test
    fun `el relleno de Google TV no es un selector`() {
        assertFalse(VisibleFilesRules.realPicker("com.android.tv.frameworkpackagestubs"))
        assertFalse(VisibleFilesRules.realPicker(null))
    }

    @Test
    fun `el de un telefono, si`() {
        assertTrue(VisibleFilesRules.realPicker("com.google.android.documentsui"))
        assertTrue(VisibleFilesRules.realPicker("com.android.documentsui"))
    }
}
