package info.breisner.rensi.iptv.videoplane

import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** mpv de mentira: apunta lo que se le pide y puede quedarse atascado. */
private class MotorFalso : MotorPlano<String> {
    val pasos: MutableList<String> = Collections.synchronizedList(mutableListOf())
    val validas = Collections.synchronizedSet(mutableSetOf("A", "B"))
    @Volatile var audio = "1"
    @Volatile var pausa = "no"
    @Volatile var atasco: CountDownLatch? = null
    private var ref = 100L

    override fun valida(superficie: String) = superficie in validas
    override fun nuevaReferencia(superficie: String) = (++ref).also { pasos += "ref+$it" }
    override fun borrarReferencia(ref: Long) { pasos += "ref-$ref" }
    override fun texto(handle: Long, nombre: String): String {
        if (nombre == "current-tracks/audio/id") return audio
        if (nombre == "pause") return pausa
        pasos += "$handle lee $nombre"
        return "v"
    }
    override fun registro(handle: Long, nivel: String) { pasos += "$handle registro $nivel" }
    override fun propiedad(handle: Long, nombre: String, valor: String): Int {
        atasco?.await()
        pasos += "$handle $nombre=$valor"
        return 0
    }
}

class MpvPlaneBindingTest {
    private val motor = MotorFalso()
    private val cola = ColaMpv(limiteMs = 200)
    private val avisos: MutableList<Pair<String, Any?>> = Collections.synchronizedList(mutableListOf())
    private val pendientes: MutableList<() -> Unit> = Collections.synchronizedList(mutableListOf())
    private fun pasaElTiempo() {
        vacia()
        while (pendientes.isNotEmpty()) pendientes.removeAt(0)()
        vacia()
    }
    private fun tamanos() = motor.pasos.filter { "surface-size" in it }.map { it.substringAfter('=') }
    private fun une() = MpvPlaneBinding(motor, cola, { it() }, { _, _ -> }, { _, f -> pendientes += f }) { e, d -> avisos += e to d["handle"] }
    private val union = une()

    private fun vacia() = cola.encola {}.get(5, TimeUnit.SECONDS)
    private fun ms(f: () -> Unit) = System.nanoTime().let { f(); (System.nanoTime() - it) / 1_000_000 }

    @Test fun `engancha y suelta en el orden que exige mpv`() {
        union.superficie("A")
        union.asocia(7, "mediacodec")
        assertTrue(union.superficiePerdida())
        assertEquals(
            listOf(
                "ref+101", "7 vo=null", "7 wid=101", "7 hwdec=mediacodec", "7 vo=mediacodec_embed", "7 vid=auto",
                "7 vid=no", "7 vo=null", "7 wid=0", "ref-101",
            ),
            motor.pasos,
        )
        assertEquals(listOf<Pair<String, Any?>>("enganchado" to 7L, "soltado" to 7L), avisos)
    }

    @Test fun `por software pinta mpv y sabe el tamano de la superficie`() {
        union.superficie("A")
        union.mide(1920, 1080)
        union.asocia(7, "no", "gpu")
        union.mide(1440, 1080)
        vacia()
        assertEquals(
            listOf(
                "ref+101", "7 vo=null", "7 wid=101", "7 hwdec=no", "7 gpu-context=android", "7 opengl-es=yes",
                "7 android-surface-size=1920x1080", "7 vo=gpu", "7 vid=auto", "7 android-surface-size=1440x1080",
            ),
            motor.pasos,
        )
        // Otro título por hardware no arrastra la salida ni el tamaño.
        motor.pasos.clear()
        union.asocia(8, "mediacodec")
        union.mide(800, 600)
        vacia()
        assertTrue("8 vo=mediacodec_embed" in motor.pasos)
        assertFalse(motor.pasos.any { "surface-size" in it || "gpu" in it })
    }

    @Test fun `en pausa, un tamano nuevo se dibuja mas de una vez y acaba en el bueno`() {
        union.superficie("A")
        union.asocia(7, "no", "gpu")
        union.mide(1440, 1080)
        pasaElTiempo()
        assertEquals("reproduciendo basta una vez", listOf("1440x1080"), tamanos())

        motor.pausa = "yes"
        motor.pasos.clear()
        union.mide(1920, 1080) // Estirar
        pasaElTiempo()
        // mpv ignora un valor repetido: el de en medio tiene que ser distinto.
        assertEquals(listOf("1920x1080", "1920x1082", "1920x1080"), tamanos())

        motor.pasos.clear()
        union.mide(1440, 1080) // Ajustar
        pasaElTiempo()
        assertEquals(listOf("1440x1080", "1440x1082", "1440x1080"), tamanos())
    }

    @Test fun `en pausa, los redibujados viejos no pisan un tamano o un reproductor nuevos`() {
        motor.pausa = "yes"
        union.superficie("A")
        union.asocia(7, "no", "gpu")
        union.mide(1920, 1080)
        vacia()
        union.mide(1440, 1080)
        pasaElTiempo()
        assertEquals(listOf("1920x1080", "1440x1080", "1440x1082", "1440x1080"), tamanos())

        motor.pasos.clear()
        union.mide(800, 600)
        vacia()
        union.asocia(8, "mediacodec")
        pasaElTiempo()
        assertEquals(listOf("800x600"), tamanos())
        // Con MediaCodec escala el compositor: nada que redibujar.
        union.mide(640, 480)
        pasaElTiempo()
        assertEquals(listOf("800x600"), tamanos())
    }

    @Test fun `sin audio nunca pone vid=no`() {
        motor.audio = ""
        union.superficie("A")
        union.asocia(7, "mediacodec")
        union.superficiePerdida()
        assertEquals(listOf("7 vo=null", "7 hwdec=no", "7 wid=0", "ref-101"), motor.pasos.takeLast(4))
    }

    @Test fun `cambiar de reproductor suelta el viejo antes de enganchar el nuevo`() {
        union.superficie("A")
        union.asocia(7, "mediacodec")
        union.asocia(8, "mediacodec")
        vacia()
        assertTrue(motor.pasos.indexOf("ref-101") < motor.pasos.indexOf("ref+102"))
        assertTrue(motor.pasos.lastIndexOf("7 wid=0") < motor.pasos.indexOf("8 vo=null"))
    }

    @Test fun `cerrar no avisa hasta que mpv suelta de verdad`() {
        union.superficie("A")
        union.asocia(7, "mediacodec")
        vacia()
        motor.atasco = CountDownLatch(1)
        val avisado = CountDownLatch(1)
        assertTrue("no bloquea al que llama", ms { union.desasocia(7) { avisado.countDown() } } < 150)
        assertFalse(avisado.await(500, TimeUnit.MILLISECONDS))
        motor.atasco!!.countDown()
        assertTrue(avisado.await(5, TimeUnit.SECONDS))
        assertEquals("ref-101", motor.pasos.last())
        assertTrue(union.libre)
    }

    @Test fun `un cierre tardio del viejo espera a lo suyo y no toca al nuevo`() {
        union.superficie("A")
        union.asocia(7, "mediacodec")
        vacia()
        motor.atasco = CountDownLatch(1)
        union.asocia(8, "mediacodec")
        val avisado = CountDownLatch(1)
        union.desasocia(7) { avisado.countDown() }
        assertFalse(avisado.await(300, TimeUnit.MILLISECONDS))
        motor.atasco!!.countDown()
        assertTrue(avisado.await(5, TimeUnit.SECONDS))
        assertFalse(union.libre)
        assertEquals("8 vid=auto", motor.pasos.last())
    }

    @Test fun `con mpv atascado una salida espera un solo limite`() {
        union.superficie("A")
        union.asocia(7, "mediacodec")
        vacia()
        motor.atasco = CountDownLatch(1)
        val total = ms {
            union.suelta("actividad_parada")
            assertFalse(union.superficiePerdida())
            union.cierra()
        }
        assertTrue("esperó $total ms", total in 190..380)
        assertTrue(cola.atascada)
        assertFalse("la referencia sigue viva", motor.pasos.contains("ref-101"))
        motor.atasco!!.countDown()
        vacia()
        assertFalse(cola.atascada)
        assertEquals(1, motor.pasos.count { it == "ref-101" })
    }

    @Test fun `otra actividad no da por cerrado lo que sigue atascado en la anterior`() {
        union.superficie("A")
        union.asocia(7, "mediacodec")
        vacia()
        motor.atasco = CountDownLatch(1)
        union.cierra()
        val avisado = CountDownLatch(1)
        une().desasocia(7) { avisado.countDown() }
        assertFalse(avisado.await(300, TimeUnit.MILLISECONDS))
        motor.atasco!!.countDown()
        assertTrue(avisado.await(5, TimeUnit.SECONDS))
    }

    @Test fun `no engancha una superficie que murio mientras esperaba`() {
        union.superficie("A")
        motor.validas.remove("A")
        union.asocia(7, "mediacodec")
        vacia()
        assertTrue(motor.pasos.isEmpty())
    }

    @Test fun `despues de cerrar no se lee ni se rechaza nada`() {
        union.superficie("A")
        union.asocia(7, "mediacodec")
        var leido: Map<String, String>? = null
        union.lee(7, listOf("vid")) { leido = it }
        vacia()
        assertEquals(mapOf("vid" to "v"), leido)
        union.cierra()
        var tarde: Map<String, String>? = emptyMap()
        union.lee(7, listOf("vid")) { tarde = it }
        assertNull(tarde)
        union.registro(7, "v")
        vacia()
        assertFalse(motor.pasos.contains("7 registro v"))
        // La superficie puede morir después que la actividad.
        assertTrue(union.superficiePerdida())
    }
}
