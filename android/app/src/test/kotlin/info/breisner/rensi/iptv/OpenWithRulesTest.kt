package info.breisner.rensi.iptv

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OpenWithRulesTest {
    private val app = "info.breisner.rensi.iptv"
    private val own = listOf("/data/user/0/$app", "/storage/1234-ABCD/Rensi/privado")

    @Test
    fun `solo archivos del almacenamiento compartido`() {
        for (path in listOf(
            "/storage/emulated/0/Download/Casa.m3u",
            "/storage/1234-ABCD/peli.mkv",
            "/storage/1234-ABCD/Rensi/privado-no/peli.mkv",
            "/mnt/media_rw/1234-ABCD/peli.mkv",
            "/storage/emulated/0/Android/data/org.otra/files/a.m3u",
        )) assertTrue(path, OpenWithRules.sharedFile(path, app, own))
        for (path in listOf(
            "/data/data/$app/shared_prefs/x.xml",
            "/data/user/0/$app/databases/x.db",
            "/data/user_de/0/$app/x",
            "/proc/self/environ",
            "/mnt/expand/5f3c-uuid/user/0/$app/shared_prefs/x.xml",
            "/mnt/expand/5f3c-uuid/media/0/Download/a.m3u",
            "/storage/1234-ABCD/Rensi/privado/x.m3u",
            "/storage/1234-abcd/rensi/PRIVADO/x.m3u",
            "/storage",
            "/storage/emulated/0/Android/data/$app/files/x.m3u",
            "/storage/emulated/0/android/DATA/$app/files/x.m3u",
            "/storage/emulated/0/Android/obb/$app",
        )) assertFalse(path, OpenWithRules.sharedFile(path, app, own))
    }

    @Test
    fun `los proveedores propios no valen`() {
        fun ok(raw: String?) = OpenWithRules.foreignAuthority(OpenWithRules.authority(raw), app)
        assertTrue(ok("media"))
        assertTrue(ok("10@com.android.providers.downloads.documents"))
        assertFalse(ok("$app.fileprovider"))
        assertFalse(ok("0@$app.fileprovider"))
        assertFalse(ok(app))
        assertFalse(ok(""))
        assertFalse(ok(null))
    }
}
