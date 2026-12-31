package info.breisner.rensi.iptv

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextDirectionHeuristics
import android.text.TextPaint
import android.text.TextUtils
import java.io.File

/**
 * Turns the artwork of a card into the image the launcher shows, and draws one
 * when there is no artwork, so that no card is ever left as a grey "…".
 *
 * Google TV crops every card to 16:9 whatever aspect ratio is declared, and
 * titles only the focused one: a film poster ends up as an unrecognisable strip
 * of its middle. For it ("wide") the whole poster is set next to its title over
 * a blurred copy of itself. Other launchers honour the aspect ratio and get the
 * poster as it is.
 *
 * The file name is a hash of everything drawn: launchers cache images by URI,
 * so a different picture must have a different address.
 */
class TvCardRenderer(private val context: Context) {
    private val cache = TvPosterCache(context)

    /**
     * [cards]: `id`, `title`, `kind` (`movie`, `series`, `episode`, `live`),
     * and optionally `art` (address), `tag` and `subtitle` (texts), `progress`
     * (0..1). Returns, per id, `uri`, `art`: whether the artwork made it within
     * [timeoutMs], and `loading`: whether it goes on downloading for the next
     * call. Blocking.
     */
    fun prepare(
        cards: List<Map<String, Any?>>,
        wide: Boolean,
        timeoutMs: Long,
    ): Map<String, Map<String, Any?>> {
        val art = cache.resolve(cards.mapNotNull { it["art"] as? String }, timeoutMs)
        val out = LinkedHashMap<String, Map<String, Any?>>()
        for (card in cards) {
            val id = card["id"] as? String ?: continue
            val source = art[card["art"] as? String]
            val file = try {
                cardFile(card, source, wide)
            } catch (t: Throwable) {
                TvHomePublisher.recordError("renderCard", t)
                source
            } ?: continue
            val loading = source == null &&
                (card["art"] as? String)?.let(cache::isLoading) == true
            out[id] = mapOf(
                "uri" to cache.uriOf(file),
                "art" to (source != null),
                "loading" to loading,
            )
        }
        cache.prune()
        return out
    }

    private fun cardFile(card: Map<String, Any?>, source: File?, wide: Boolean): File {
        val live = card["kind"] == "live"
        // As is: nothing to add to a poster shown whole.
        if (source != null && !wide && !live) return source
        val title = (card["title"] as? String).orEmpty().trim()
        val tag = (card["tag"] as? String).orEmpty()
        val subtitle = (card["subtitle"] as? String).orEmpty()
        val percent = (((card["progress"] as? Number)?.toDouble() ?: 0.0) * 100)
            .toInt().coerceIn(0, 100)
        val name = cache.nameOf(
            "card$VERSION|$wide|$live|${source?.name}|$title|$tag|$subtitle|$percent",
        )
        return cache.store(name) {
            val poster = source?.let { BitmapFactory.decodeFile(it.path) }
            when {
                wide -> wideCard(poster, live, title, tag, subtitle, percent)
                live -> plainCard(LIVE_SIZE, LIVE_SIZE, poster, title)
                else -> plainCard(POSTER_WIDTH, POSTER_HEIGHT, null, title)
            }
        }
    }

    private fun wideCard(
        poster: Bitmap?,
        live: Boolean,
        title: String,
        tag: String,
        subtitle: String,
        percent: Int,
    ): Bitmap {
        val bitmap = Bitmap.createBitmap(WIDE_WIDTH, WIDE_HEIGHT, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val w = WIDE_WIDTH.toFloat()
        val h = WIDE_HEIGHT.toFloat()
        val landscape = poster != null && !live && poster.width > poster.height * 1.2f
        drawBackground(canvas, if (live) null else poster, w, h, blurred = !landscape)

        // Whether the text goes beside the picture or over a full-size one.
        var textLeft = MARGIN
        if (landscape) {
            canvas.drawRect(
                0f, h * 0.35f, w, h,
                Paint().apply {
                    shader = LinearGradient(
                        0f, h * 0.35f, 0f, h, 0x000B0A09, 0xE60B0A09.toInt(),
                        Shader.TileMode.CLAMP,
                    )
                },
            )
        } else if (poster != null) {
            val boxH = h - 2 * MARGIN
            val boxW = if (live) boxH * 0.75f else boxH * 0.72f
            val scale = minOf(boxW / poster.width, boxH / poster.height)
            val pw = poster.width * scale
            val ph = poster.height * scale
            val left = MARGIN + (boxW - pw) / 2
            val top = (h - ph) / 2
            drawImage(canvas, poster, RectF(left, top, left + pw, top + ph), if (live) 0f else 14f)
            textLeft = MARGIN + boxW + 28f
        }

        val textWidth = (w - textLeft - MARGIN).toInt()
        val tagLayout = textOf(tag.uppercase(), textWidth, 24f, 1, ACCENT_TEXT, bold = true)
        val titleLayout = textOf(title, textWidth, 40f, if (landscape) 2 else 4, Color.WHITE, true)
        val subtitleLayout = textOf(subtitle, textWidth, 28f, 2, 0xFFD9D2CC.toInt(), false)
        val layouts = listOfNotNull(tagLayout, titleLayout, subtitleLayout)
        val barSpace = if (percent > 0) 40f else 0f
        val total = layouts.sumOf { it.height } + GAP * (layouts.size - 1).coerceAtLeast(0)
        var y = if (landscape) h - MARGIN - barSpace - total else (h - barSpace - total) / 2
        y = y.coerceAtLeast(12f)
        for (layout in layouts) {
            canvas.save()
            canvas.translate(textLeft, y)
            layout.draw(canvas)
            canvas.restore()
            y += layout.height + GAP
        }

        if (percent > 0) {
            val top = h - MARGIN - 12f
            val track = RectF(textLeft, top, w - MARGIN, top + 12f)
            canvas.drawRoundRect(track, 6f, 6f, paintOf(0x66FFFFFF))
            // Never narrower than its own round ends.
            val right = (track.left + track.width() * percent / 100f).coerceAtLeast(track.left + 12f)
            canvas.drawRoundRect(RectF(track.left, top, right, track.bottom), 6f, 6f, paintOf(ACCENT))
        }
        return bitmap
    }

    /** The title (or a channel's logo) on the app's own background. */
    private fun plainCard(width: Int, height: Int, logo: Bitmap?, title: String): Bitmap {
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        drawBackground(canvas, null, width.toFloat(), height.toFloat(), blurred = false)
        if (logo != null) {
            val box = width * 0.74f
            val scale = minOf(box / logo.width, box / logo.height)
            val lw = logo.width * scale
            val lh = logo.height * scale
            val left = (width - lw) / 2
            val top = (height - lh) / 2
            drawImage(canvas, logo, RectF(left, top, left + lw, top + lh), 0f)
            return bitmap
        }
        textOf(title, (width - 2 * MARGIN).toInt(), 44f, 6, Color.WHITE, true, centered = true)
            ?.let {
                canvas.translate(MARGIN, (height - it.height) / 2f)
                it.draw(canvas)
            }
        return bitmap
    }

    private fun drawBackground(
        canvas: Canvas,
        image: Bitmap?,
        w: Float,
        h: Float,
        blurred: Boolean,
    ) {
        canvas.drawColor(BACKGROUND)
        if (image == null) {
            canvas.drawRect(
                0f, 0f, w, h,
                Paint().apply {
                    shader = LinearGradient(
                        0f, 0f, w, h, 0xFF3A2019.toInt(), BACKGROUND, Shader.TileMode.CLAMP,
                    )
                },
            )
            return
        }
        val source = if (blurred) blur(image) else image
        val scale = maxOf(w / source.width, h / source.height)
        val sw = source.width * scale
        val sh = source.height * scale
        val left = (w - sw) / 2
        val top = (h - sh) / 2
        canvas.drawBitmap(source, null, RectF(left, top, left + sw, top + sh), IMAGE_PAINT)
        if (blurred) canvas.drawColor(0xA60B0A09.toInt())
    }

    /**
     * Halved until only a few pixels are left and doubled back: a smooth blur
     * that costs next to nothing and needs no RenderScript.
     */
    private fun blur(image: Bitmap): Bitmap {
        var b = image
        while (b.width > 10 && b.height > 10) {
            b = Bitmap.createScaledBitmap(b, b.width / 2, b.height / 2, true)
        }
        while (b.width < 160) {
            b = Bitmap.createScaledBitmap(b, b.width * 2, b.height * 2, true)
        }
        return b
    }

    private fun drawImage(canvas: Canvas, image: Bitmap, into: RectF, radius: Float) {
        canvas.save()
        if (radius > 0) {
            canvas.clipPath(Path().apply { addRoundRect(into, radius, radius, Path.Direction.CW) })
        }
        canvas.drawBitmap(image, null, into, IMAGE_PAINT)
        canvas.restore()
    }

    private fun textOf(
        text: String,
        width: Int,
        size: Float,
        lines: Int,
        color: Int,
        bold: Boolean,
        centered: Boolean = false,
    ): StaticLayout? {
        if (text.isBlank()) return null
        val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = size
            this.color = color
            typeface = if (bold) Typeface.create("sans-serif-medium", Typeface.BOLD) else Typeface.DEFAULT
        }
        return StaticLayout.Builder.obtain(text, 0, text.length, paint, width)
            .setMaxLines(lines)
            .setEllipsize(TextUtils.TruncateAt.END)
            .setIncludePad(false)
            .setTextDirection(TextDirectionHeuristics.FIRSTSTRONG_LTR)
            .setAlignment(
                if (centered) Layout.Alignment.ALIGN_CENTER else Layout.Alignment.ALIGN_NORMAL,
            )
            .build()
    }

    private fun paintOf(value: Int) = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = value }

    companion object {
        /** Raise when the drawing changes: it is part of the image's address. */
        private const val VERSION = 2

        // A Google TV card is 392 px wide on a 1080p home, 424 when focused.
        private const val WIDE_WIDTH = 720
        private const val WIDE_HEIGHT = 405
        private const val POSTER_WIDTH = 400
        private const val POSTER_HEIGHT = 600
        private const val LIVE_SIZE = 400
        private const val MARGIN = 28f
        private const val GAP = 10
        private const val BACKGROUND = 0xFF0B0A09.toInt()
        private const val ACCENT = 0xFFD9663F.toInt()
        private const val ACCENT_TEXT = 0xFFF0906C.toInt()
        private val IMAGE_PAINT = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG)
    }
}
