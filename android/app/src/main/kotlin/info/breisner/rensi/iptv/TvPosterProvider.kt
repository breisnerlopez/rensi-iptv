package info.breisner.rensi.iptv

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.ParcelFileDescriptor
import androidx.tvprovider.media.tv.TvContractCompat
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Callable
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Future
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/**
 * Serves the posters of the home-screen cards to the TV launcher.
 *
 * The launcher loads card images in its own process, where the app's cleartext
 * permission does not apply: the `http://` artwork of most IPTV panels never
 * loads there. The app downloads it instead ([TvPosterCache]) and publishes
 * `content://` URIs that end here, usually of a card composed from it
 * ([TvCardRenderer]).
 *
 * Exported because there is no way to know which process draws the cards, and a
 * per-URI grant is lost on reboot while the cards are not. It is read-only,
 * cannot be listed, and file names are salted hashes: nothing but the poster of
 * a card one already holds can be read.
 */
class TvPosterProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    override fun getType(uri: Uri): String? = when {
        TvPosterCache.fileFor(context, uri) == null -> null
        uri.lastPathSegment?.endsWith(".png") == true -> "image/png"
        else -> "image/jpeg"
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw FileNotFoundException("read-only")
        val file = TvPosterCache.fileFor(context, uri)
            ?: throw FileNotFoundException("no such poster")
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor? = null

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int = 0
}

/**
 * On-disk cache of card posters, already scaled to card size. Lives in the
 * files directory: the system empties the cache directory at will, and the
 * published cards would lose their image.
 */
class TvPosterCache(private val context: Context) {

    /**
     * Downloads (or finds) each of [urls] and returns url → image file for those
     * available within [timeoutMs]. Slower downloads go on in the
     * background and are found by the next call. Blocking.
     */
    fun resolve(urls: List<String>, timeoutMs: Long): Map<String, File> {
        val found = LinkedHashMap<String, File>()
        val waiting = LinkedHashMap<String, Future<File?>>()
        for (url in urls.distinct()) {
            val cached = cachedFile(url)
            if (cached != null) {
                // Keeps what is on the home screen out of reach of prune().
                cached.setLastModified(System.currentTimeMillis())
                found[url] = cached
            } else if (!recentlyFailed(url)) {
                waiting[url] = enqueue(url)
            }
        }
        val deadline = System.currentTimeMillis() + timeoutMs
        for ((url, future) in waiting) {
            val left = (deadline - System.currentTimeMillis()).coerceAtLeast(1)
            try {
                future.get(left, TimeUnit.MILLISECONDS)?.let { found[url] = it }
            } catch (_: Exception) {
                // Still downloading, or failed: this card goes without it.
            }
        }
        return found
    }

    /**
     * The image called [name], drawn by [draw] unless it is already there.
     * Cards carry no transparency, hence always JPEG.
     */
    fun store(name: String, draw: () -> Bitmap): File {
        val target = File(directory(context), "$name.jpg")
        if (target.isFile) {
            target.setLastModified(System.currentTimeMillis())
            return target
        }
        return write(name, draw(), png = false)
    }

    /** Keeps the images of [uris] out of reach of [prune]. */
    fun keep(uris: List<String>) {
        val now = System.currentTimeMillis()
        for (uri in uris) fileFor(context, Uri.parse(uri))?.setLastModified(now)
    }

    /** Whether the download of [url] goes on after [resolve] gave up waiting. */
    fun isLoading(url: String): Boolean = synchronized(inFlight) { inFlight.containsKey(url) }

    /** File count, size and recent failures, for the diagnostics screen. */
    fun status(): Map<String, Any?> {
        val files = directory(context).listFiles() ?: emptyArray()
        return mapOf(
            "files" to files.size,
            "bytes" to files.sumOf { it.length() },
            "failed" to failures.size,
            "lastFailure" to lastFailure,
        )
    }

    fun uriOf(file: File): String =
        "content://${authority(context)}/${file.name}"

    private fun cachedFile(url: String): File? {
        val name = nameOf(url)
        return listOf("$name.jpg", "$name.png")
            .map { File(directory(context), it) }
            .firstOrNull { it.isFile }
    }

    private fun recentlyFailed(url: String): Boolean {
        val at = failures[url] ?: return false
        if (System.currentTimeMillis() - at < RETRY_AFTER_MS) return true
        failures.remove(url)
        return false
    }

    // The lock makes "register" and "unregister" exclusive, so a download that
    // ends at once cannot stay registered for ever.
    private fun enqueue(url: String): Future<File?> = synchronized(inFlight) {
        inFlight[url] ?: pool.submit(
            Callable<File?> {
                try {
                    download(url)
                } catch (t: Throwable) {
                    // Throwable: a huge image may end in OutOfMemoryError.
                    if (failures.size > MAX_FAILURES) failures.clear()
                    failures[url] = System.currentTimeMillis()
                    // Never the message: it can carry the URL.
                    lastFailure = if (t is HttpStatus) "HTTP ${t.code}" else t.javaClass.simpleName
                    null
                } finally {
                    synchronized(inFlight) { inFlight.remove(url) }
                }
            },
        ).also { inFlight[url] = it }
    }

    private fun download(url: String): File {
        val bytes = fetch(url)
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        val w = bounds.outWidth
        val h = bounds.outHeight
        if (w <= 0 || h <= 0) throw IOException("not an image")
        val scale = minOf(1.0, MAX_WIDTH.toDouble() / w, MAX_HEIGHT.toDouble() / h)
        val tw = (w * scale).toInt().coerceAtLeast(1)
        val th = (h * scale).toInt().coerceAtLeast(1)
        var sample = 1
        while (w / (sample * 2) >= tw && h / (sample * 2) >= th) sample *= 2
        val decoded = BitmapFactory.decodeByteArray(
            bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample },
        ) ?: throw IOException("not an image")
        val bitmap = if (decoded.width > tw || decoded.height > th) {
            Bitmap.createScaledBitmap(decoded, tw, th, true)
        } else {
            decoded
        }
        // Channel logos are usually transparent; JPEG would turn that black.
        return write(nameOf(url), bitmap, png = bitmap.hasAlpha())
    }

    private fun write(name: String, bitmap: Bitmap, png: Boolean): File {
        val dir = directory(context)
        dir.mkdirs()
        val temp = File(dir, "$name.${UUID.randomUUID()}.tmp")
        try {
            FileOutputStream(temp).use { out ->
                val format =
                    if (png) Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG
                if (!bitmap.compress(format, 85, out)) throw IOException("compress")
            }
            // Renamed when complete: the launcher never reads half a file.
            val target = File(dir, if (png) "$name.png" else "$name.jpg")
            if (!temp.renameTo(target)) throw IOException("rename")
            return target
        } finally {
            temp.delete()
        }
    }

    private fun fetch(url: String): ByteArray {
        // The timeouts below are per connection and per read: a server that lets
        // out a byte now and then would keep one of the few threads for ever.
        val deadline = System.nanoTime() + MAX_FETCH_NS
        var current = URL(url)
        // By hand: HttpURLConnection does not follow http → https.
        for (hop in 0..MAX_REDIRECTS) {
            if (current.protocol != "http" && current.protocol != "https") {
                throw IOException("scheme")
            }
            val connection = current.openConnection() as HttpURLConnection
            try {
                connection.connectTimeout = 6_000
                connection.readTimeout = 8_000
                connection.instanceFollowRedirects = false
                val code = connection.responseCode
                if (code in 300..399) {
                    val location = connection.getHeaderField("Location")
                        ?: throw HttpStatus(code)
                    current = URL(current, location)
                    continue
                }
                if (code != HttpURLConnection.HTTP_OK) throw HttpStatus(code)
                val out = ByteArrayOutputStream()
                connection.inputStream.use { input ->
                    val buffer = ByteArray(16 * 1024)
                    while (true) {
                        val n = input.read(buffer)
                        if (n < 0) break
                        if (out.size() + n > MAX_DOWNLOAD) throw IOException("too big")
                        if (System.nanoTime() > deadline) throw IOException("too slow")
                        out.write(buffer, 0, n)
                    }
                }
                return out.toByteArray()
            } finally {
                connection.disconnect()
            }
        }
        throw IOException("redirects")
    }

    /**
     * Drops what no card has used for a month and, over the size limit, the
     * oldest first. Files touched in the last hour are never dropped: they are
     * what is being published.
     */
    fun prune() {
        val now = System.currentTimeMillis()
        val files = (directory(context).listFiles() ?: return)
            .map { it to it.lastModified() }
            .sortedBy { it.second }
        var total = files.sumOf { it.first.length() }
        for ((file, modified) in files) {
            val age = now - modified
            if (age < KEEP_MS) break
            if (total <= MAX_BYTES && age < MAX_AGE_MS && !file.name.endsWith(".tmp")) continue
            val size = file.length()
            if (file.delete()) total -= size
        }
    }

    /** A name nobody outside the app can guess for the image of [key]. */
    fun nameOf(key: String): String {
        val digest = MessageDigest.getInstance("SHA-256")
            .digest("${salt()}\n$key".toByteArray(Charsets.UTF_8))
        return digest.take(20).joinToString("") { "%02x".format(it.toInt() and 0xff) }
    }

    private fun salt(): String = synchronized(inFlight) {
        val prefs = context.getSharedPreferences("tvhome_posters", Context.MODE_PRIVATE)
        prefs.getString("salt", null) ?: UUID.randomUUID().toString().also {
            // commit: the names on disk depend on it from now on.
            prefs.edit().putString("salt", it).commit()
        }
    }

    private class HttpStatus(val code: Int) : IOException()

    companion object {
        // A card is about 200 dp wide: twice that is sharp on a 1080p home.
        private const val MAX_WIDTH = 480
        private const val MAX_HEIGHT = 600
        private const val MAX_DOWNLOAD = 6 * 1024 * 1024
        private const val MAX_FETCH_NS = 25_000_000_000L
        private const val MAX_REDIRECTS = 4
        private const val MAX_BYTES = 24L * 1024 * 1024
        private const val KEEP_MS = 60L * 60 * 1000
        private const val MAX_AGE_MS = 30L * 24 * 60 * 60 * 1000
        private const val RETRY_AFTER_MS = 10L * 60 * 1000
        private const val MAX_FAILURES = 500

        // Process-wide: the activity (and its publisher) can be re-created
        // while downloads are running.
        private val pool = ThreadPoolExecutor(
            3, 3, 10, TimeUnit.SECONDS, LinkedBlockingQueue(),
        ).apply { allowCoreThreadTimeOut(true) }
        private val inFlight = HashMap<String, Future<File?>>()
        private val failures = ConcurrentHashMap<String, Long>()

        @Volatile
        private var lastFailure: String? = null

        fun authority(context: Context): String = "${context.packageName}.tvhome.posters"

        private fun directory(context: Context): File =
            File(context.filesDir, "tvhome_posters")

        /** The file behind [uri], or null unless it is exactly one of ours. */
        fun fileFor(context: Context?, uri: Uri): File? {
            if (context == null || uri.authority != authority(context)) return null
            val name = uri.lastPathSegment ?: return null
            if (!TvHomeRules.isPosterPath(uri.pathSegments)) return null
            return File(directory(context), name).takeIf { it.isFile }
        }

        /** The aspect ratio constant closest to the cached poster [uri]. */
        fun aspectRatioOf(context: Context, uri: Uri): Int? {
            val file = fileFor(context, uri) ?: return null
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.path, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
            val ratio = bounds.outWidth.toFloat() / bounds.outHeight
            return when {
                ratio > 1.6f -> TvContractCompat.PreviewPrograms.ASPECT_RATIO_16_9
                ratio > 1.42f -> TvContractCompat.PreviewPrograms.ASPECT_RATIO_3_2
                ratio > 1.17f -> TvContractCompat.PreviewPrograms.ASPECT_RATIO_4_3
                ratio > 0.85f -> TvContractCompat.PreviewPrograms.ASPECT_RATIO_1_1
                ratio > 0.68f -> TvContractCompat.PreviewPrograms.ASPECT_RATIO_MOVIE_POSTER
                else -> TvContractCompat.PreviewPrograms.ASPECT_RATIO_2_3
            }
        }
    }
}
