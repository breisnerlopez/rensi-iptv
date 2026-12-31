package info.breisner.rensi.iptv.videoplane

import android.os.Build
import info.breisner.rensi.iptv.VideoDeviceInfo

/**
 * ¿Lleva la TV un chip MediaTek? Es la regla de `lib/utils/video_decoder_policy.dart`
 * (`isMediaTekTv`), repetida porque la transparencia de la ventana se decide antes de
 * que arranque Dart. Las dos pasan la misma tabla: `test/fixtures/mediatek_tv.txt`.
 *
 * No enumera los códecs, que en una TV lenta tarda y esto corre en el hilo principal;
 * Dart tampoco los mira para esto. Una TV reconocible solo por ellos queda en textura.
 */
internal object MediaTekTv {
    private val chip = Regex("""^mt\d""")

    fun es(fabricante: String, vararg nombres: String): Boolean =
        fabricante.trim().lowercase() == "mediatek" ||
            nombres.any { n -> n.trim().lowercase().let { chip.containsMatchIn(it) || it == "merak" } }

    val esta: Boolean by lazy {
        val conSoc = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
        es(
            if (conSoc) Build.SOC_MANUFACTURER else "",
            Build.HARDWARE, Build.BOARD, VideoDeviceInfo.systemProperty("ro.board.platform"),
            if (conSoc) Build.SOC_MODEL else "",
        )
    }

    /** Sin tocar el ajuste (o con un valor que no se conoce), el plano solo en MediaTek. */
    fun quierePlano(ajuste: Any?, mediaTek: () -> Boolean): Boolean = when (ajuste) {
        "plano" -> true
        "textura" -> false
        else -> mediaTek()
    }
}
