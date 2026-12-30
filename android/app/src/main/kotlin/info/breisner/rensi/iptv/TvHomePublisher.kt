package info.breisner.rensi.iptv

import android.content.ContentUris
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import android.os.Build
import androidx.tvprovider.media.tv.Channel
import androidx.tvprovider.media.tv.ChannelLogoUtils
import androidx.tvprovider.media.tv.PreviewProgram
import androidx.tvprovider.media.tv.TvContractCompat
import androidx.tvprovider.media.tv.WatchNextProgram

/**
 * Publishes Rensi's content on the Android TV / Google TV home screen:
 *
 *  - one *preview channel* (a row) per section the user enabled — movies,
 *    series, live TV — each filled with poster cards that deep-link back into
 *    the app, and
 *  - the system "Watch Next" row ("Seguir viendo" on Google TV) with the titles
 *    the user left unfinished.
 *
 * The TV provider scopes every query/delete to the calling package, so the
 * blanket deletes below only ever touch Rensi's own rows.
 *
 * Deep links carry ids only (playlist, type, stream id) — never a stream URL,
 * which for Xtream embeds the subscription's user and password and would be
 * readable by the launcher.
 *
 * All methods do blocking provider I/O: call them off the main thread.
 */
class TvHomePublisher(private val context: Context) {

    /** Preview channels exist from API 26; older TVs simply get no rows. */
    fun isSupported(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            context.packageManager.hasSystemFeature("android.software.leanback")

    /**
     * Creates or updates the row identified by [key] and replaces its cards
     * with [programs]. Returns the number of cards published.
     */
    fun syncChannel(
        key: String,
        name: String,
        appLink: String,
        programs: List<Map<String, Any?>>,
    ): Int {
        if (!isSupported()) return 0
        val resolver = context.contentResolver
        var channelId = findChannelId(key)
        val values = Channel.Builder()
            .setType(TvContractCompat.Channels.TYPE_PREVIEW)
            .setDisplayName(name)
            .setAppLinkIntentUri(Uri.parse(appLink))
            .setInternalProviderId(key)
            .build()
            .toContentValues()
        if (channelId == null) {
            val uri = resolver.insert(TvContractCompat.Channels.CONTENT_URI, values)
                ?: return 0
            channelId = ContentUris.parseId(uri)
            appIconBitmap()?.let { ChannelLogoUtils.storeChannelLogo(context, channelId, it) }
            // The first row of an app is shown automatically; for the others the
            // launcher decides (it may ask the user). Requesting is harmless.
            try {
                TvContractCompat.requestChannelBrowsable(context, channelId)
            } catch (_: Exception) {
                // Some launchers reject the request; the row still exists and the
                // user can enable it from the launcher's channel settings.
            }
        } else {
            resolver.update(TvContractCompat.buildChannelUri(channelId), values, null, null)
        }

        // Replace the cards wholesale: the lists are small (≤ ~20) and a full
        // replace cannot leave stale cards of titles that left the catalogue.
        resolver.delete(
            TvContractCompat.buildPreviewProgramsUriForChannel(channelId), null, null,
        )
        var published = 0
        for ((index, p) in programs.withIndex()) {
            val title = p["title"] as? String ?: continue
            val link = p["link"] as? String ?: continue
            val id = p["id"] as? String ?: continue
            val type = p["type"] as? String
            val builder = PreviewProgram.Builder()
                .setChannelId(channelId)
                .setType(previewType(type))
                .setTitle(title)
                .setIntentUri(Uri.parse(link))
                .setInternalProviderId(id)
                // Higher weight sorts first: keep the order Dart sent.
                .setWeight(programs.size - index)
            (p["description"] as? String)?.takeIf { it.isNotBlank() }
                ?.let { builder.setDescription(it) }
            (p["poster"] as? String)?.takeIf { it.startsWith("http") }?.let {
                builder.setPosterArtUri(Uri.parse(it))
                builder.setPosterArtAspectRatio(
                    if (type == "live") TvContractCompat.PreviewPrograms.ASPECT_RATIO_1_1
                    else TvContractCompat.PreviewPrograms.ASPECT_RATIO_MOVIE_POSTER,
                )
            }
            if (type == "live") builder.setLive(true)
            if (resolver.insert(
                    TvContractCompat.PreviewPrograms.CONTENT_URI,
                    builder.build().toContentValues(),
                ) != null
            ) {
                published++
            }
        }
        return published
    }

    /** Removes the row identified by [key] (and its cards). */
    fun removeChannel(key: String): Boolean {
        if (!isSupported()) return false
        val channelId = findChannelId(key) ?: return false
        return context.contentResolver.delete(
            TvContractCompat.buildChannelUri(channelId), null, null,
        ) > 0
    }

    /** Replaces Rensi's entries in the system "Watch Next" row. */
    fun syncWatchNext(items: List<Map<String, Any?>>): Int {
        if (!isSupported()) return 0
        val resolver = context.contentResolver
        resolver.delete(TvContractCompat.WatchNextPrograms.CONTENT_URI, null, null)
        var published = 0
        for (p in items) {
            val title = p["title"] as? String ?: continue
            val link = p["link"] as? String ?: continue
            val id = p["id"] as? String ?: continue
            val type = p["type"] as? String
            val position = (p["positionMs"] as? Number)?.toInt() ?: 0
            val duration = (p["durationMs"] as? Number)?.toInt() ?: 0
            val engaged = (p["lastEngagementMs"] as? Number)?.toLong()
                ?: System.currentTimeMillis()
            val builder = WatchNextProgram.Builder()
                .setType(previewType(type))
                .setWatchNextType(TvContractCompat.WatchNextPrograms.WATCH_NEXT_TYPE_CONTINUE)
                .setLastEngagementTimeUtcMillis(engaged)
                .setTitle(title)
                .setIntentUri(Uri.parse(link))
                .setInternalProviderId(id)
            if (duration > 0) {
                builder.setDurationMillis(duration)
                builder.setLastPlaybackPositionMillis(position.coerceIn(0, duration))
            }
            (p["description"] as? String)?.takeIf { it.isNotBlank() }
                ?.let { builder.setDescription(it) }
            (p["poster"] as? String)?.takeIf { it.startsWith("http") }?.let {
                builder.setPosterArtUri(Uri.parse(it))
                builder.setPosterArtAspectRatio(
                    TvContractCompat.PreviewPrograms.ASPECT_RATIO_MOVIE_POSTER,
                )
            }
            if (resolver.insert(
                    TvContractCompat.WatchNextPrograms.CONTENT_URI,
                    builder.build().toContentValues(),
                ) != null
            ) {
                published++
            }
        }
        return published
    }

    /** What is currently published, for the settings screen and for tests. */
    fun status(): Map<String, Any> {
        if (!isSupported()) return mapOf("supported" to false)
        val resolver = context.contentResolver
        val channels = HashMap<String, Int>()
        resolver.query(
            TvContractCompat.Channels.CONTENT_URI,
            arrayOf(
                TvContractCompat.Channels._ID,
                TvContractCompat.Channels.COLUMN_INTERNAL_PROVIDER_ID,
            ),
            null, null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                val key = c.getString(1) ?: continue
                channels[key] = countRows(
                    TvContractCompat.buildPreviewProgramsUriForChannel(c.getLong(0)),
                )
            }
        }
        return mapOf(
            "supported" to true,
            "channels" to channels,
            "watchNext" to countRows(TvContractCompat.WatchNextPrograms.CONTENT_URI),
        )
    }

    private fun countRows(uri: Uri): Int =
        context.contentResolver.query(uri, arrayOf("_id"), null, null, null)
            ?.use { it.count } ?: 0

    private fun findChannelId(key: String): Long? {
        context.contentResolver.query(
            TvContractCompat.Channels.CONTENT_URI,
            arrayOf(
                TvContractCompat.Channels._ID,
                TvContractCompat.Channels.COLUMN_INTERNAL_PROVIDER_ID,
            ),
            null, null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                if (c.getString(1) == key) return c.getLong(0)
            }
        }
        return null
    }

    private fun previewType(type: String?): Int = when (type) {
        "series" -> TvContractCompat.PreviewPrograms.TYPE_TV_SERIES
        "episode" -> TvContractCompat.PreviewPrograms.TYPE_TV_EPISODE
        "live" -> TvContractCompat.PreviewPrograms.TYPE_CHANNEL
        else -> TvContractCompat.PreviewPrograms.TYPE_MOVIE
    }

    /** The launcher icon as a bitmap (adaptive icons can't be decoded directly). */
    private fun appIconBitmap(): Bitmap? = try {
        val drawable = context.packageManager.getApplicationIcon(context.packageName)
        val size = 160
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        drawable.setBounds(0, 0, size, size)
        drawable.draw(canvas)
        bitmap
    } catch (_: Exception) {
        null
    }
}
