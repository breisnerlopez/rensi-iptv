package info.breisner.rensi.iptv

import android.content.ComponentName
import android.content.ContentUris
import android.content.Context
import android.content.Intent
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
 * readable by the launcher. They are stored as explicit intents addressed to
 * [MainActivity], so opening a card never goes through intent resolution.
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
            .setAppLinkIntentUri(explicitUri(appLink))
            .setInternalProviderId(key)
            .build()
            .toContentValues()
        if (channelId == null) {
            val uri = resolver.insert(TvContractCompat.Channels.CONTENT_URI, values)
                ?: return 0
            channelId = ContentUris.parseId(uri)
            try {
                appIconBitmap()?.let {
                    ChannelLogoUtils.storeChannelLogo(context, channelId, it)
                }
            } catch (_: Exception) {
                // A row without logo is still a row.
            }
            // Granted without asking only for the first row an app ever
            // requests; for the others this is a no-op and the user is asked
            // from Settings instead (see browsableRequestIntent).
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
                .setIntentUri(explicitUri(link))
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

    /**
     * Removes the row identified by [key] (and its cards). Only for a row the
     * user switched off: a row created again starts hidden and has to be
     * confirmed by the user once more.
     */
    fun removeChannel(key: String): Boolean {
        if (!isSupported()) return false
        val channelId = findChannelId(key) ?: return false
        return context.contentResolver.delete(
            TvContractCompat.buildChannelUri(channelId), null, null,
        ) > 0
    }

    /**
     * Empties the row identified by [key] but keeps the row itself (and with it
     * the user's decision to show it): the launcher does not display a row
     * without cards. Never creates the row.
     */
    fun clearChannel(key: String): Boolean {
        if (!isSupported()) return false
        val channelId = findChannelId(key) ?: return false
        context.contentResolver.delete(
            TvContractCompat.buildPreviewProgramsUriForChannel(channelId), null, null,
        )
        return true
    }

    /**
     * The intent that makes the system ask the user to add the row [key] to the
     * home screen, or null when there is nothing to ask (no such row, or it is
     * already shown — see [isChannelBrowsable]). Must be started for result from
     * an Activity, as a consequence of a user action.
     */
    fun browsableRequestIntent(key: String): Intent? {
        if (!isSupported()) return null
        val channelId = findChannelId(key) ?: return null
        return Intent(TvContractCompat.ACTION_REQUEST_CHANNEL_BROWSABLE)
            .putExtra(TvContractCompat.EXTRA_CHANNEL_ID, channelId)
    }

    /** Whether the launcher actually shows the row [key]. */
    fun isChannelBrowsable(key: String): Boolean {
        if (!isSupported()) return false
        context.contentResolver.query(
            TvContractCompat.Channels.CONTENT_URI,
            arrayOf(
                TvContractCompat.Channels.COLUMN_INTERNAL_PROVIDER_ID,
                TvContractCompat.Channels.COLUMN_BROWSABLE,
            ),
            null, null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                if (c.getString(0) == key) return c.getInt(1) != 0
            }
        }
        return false
    }

    /**
     * Brings Rensi's entries in the system "Watch Next" row in line with
     * [items], matching rows by internal provider id:
     *
     *  - an entry already there is updated in place;
     *  - an entry the user removed on the launcher (the launcher does not
     *    delete it, it sets `browsable = 0`) is left alone so it does not come
     *    back — unless the title was watched again after that, in which case it
     *    is replaced by a fresh row (an app cannot make a row browsable again);
     *  - a visible entry that is no longer in [items] is deleted. Removed ones
     *    are kept as a marker even then: the title may re-enter [items] later
     *    without having been watched (list cap, playlist switch).
     *
     * [purge] wipes everything, markers included (the user switched the
     * feature off). Returns the number of entries written.
     */
    fun syncWatchNext(items: List<Map<String, Any?>>, purge: Boolean): Int {
        if (!isSupported()) return 0
        val resolver = context.contentResolver
        if (purge) {
            resolver.delete(TvContractCompat.WatchNextPrograms.CONTENT_URI, null, null)
            return 0
        }

        class Existing(val rowId: Long, val browsable: Boolean, val engaged: Long)
        val existing = HashMap<String, Existing>()
        // Rows that can't be matched (no id, or a duplicate id) are dropped.
        val unmatched = ArrayList<Long>()
        resolver.query(
            TvContractCompat.WatchNextPrograms.CONTENT_URI,
            arrayOf(
                TvContractCompat.WatchNextPrograms._ID,
                TvContractCompat.WatchNextPrograms.COLUMN_INTERNAL_PROVIDER_ID,
                TvContractCompat.WatchNextPrograms.COLUMN_BROWSABLE,
                TvContractCompat.WatchNextPrograms.COLUMN_LAST_ENGAGEMENT_TIME_UTC_MILLIS,
            ),
            null, null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                val rowId = c.getLong(0)
                val id = c.getString(1)
                if (id == null || existing.containsKey(id)) {
                    unmatched.add(rowId)
                } else {
                    existing[id] = Existing(rowId, c.getInt(2) != 0, c.getLong(3))
                }
            }
        }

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
            val current = existing.remove(id)
            if (current != null && !current.browsable) {
                // Removed by the user and not watched since: stays removed.
                if (engaged <= current.engaged) continue
                resolver.delete(watchNextUri(current.rowId), null, null)
            }
            val builder = WatchNextProgram.Builder()
                .setType(previewType(type))
                .setWatchNextType(TvContractCompat.WatchNextPrograms.WATCH_NEXT_TYPE_CONTINUE)
                .setLastEngagementTimeUtcMillis(engaged)
                .setTitle(title)
                .setIntentUri(explicitUri(link))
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
            val values = builder.build().toContentValues()
            val written = if (current != null && current.browsable) {
                resolver.update(watchNextUri(current.rowId), values, null, null) > 0
            } else {
                resolver.insert(TvContractCompat.WatchNextPrograms.CONTENT_URI, values) != null
            }
            if (written) published++
        }

        for (stale in existing.values) {
            if (stale.browsable) resolver.delete(watchNextUri(stale.rowId), null, null)
        }
        for (rowId in unmatched) {
            resolver.delete(watchNextUri(rowId), null, null)
        }
        return published
    }

    /**
     * What is currently published, for the settings screen and for tests:
     * cards per row, whether the launcher shows each row, and the Watch Next
     * entries still visible (the ones the user removed do not count).
     */
    fun status(): Map<String, Any> {
        if (!isSupported()) return mapOf("supported" to false)
        val resolver = context.contentResolver
        val channels = HashMap<String, Int>()
        val browsable = HashMap<String, Boolean>()
        resolver.query(
            TvContractCompat.Channels.CONTENT_URI,
            arrayOf(
                TvContractCompat.Channels._ID,
                TvContractCompat.Channels.COLUMN_INTERNAL_PROVIDER_ID,
                TvContractCompat.Channels.COLUMN_BROWSABLE,
            ),
            null, null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                val key = c.getString(1) ?: continue
                channels[key] = countRows(
                    TvContractCompat.buildPreviewProgramsUriForChannel(c.getLong(0)),
                )
                browsable[key] = c.getInt(2) != 0
            }
        }
        var watchNext = 0
        resolver.query(
            TvContractCompat.WatchNextPrograms.CONTENT_URI,
            arrayOf(TvContractCompat.WatchNextPrograms.COLUMN_BROWSABLE),
            null, null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                if (c.getInt(0) != 0) watchNext++
            }
        }
        return mapOf(
            "supported" to true,
            "channels" to channels,
            "browsable" to browsable,
            "watchNext" to watchNext,
        )
    }

    private fun watchNextUri(rowId: Long): Uri =
        ContentUris.withAppendedId(TvContractCompat.WatchNextPrograms.CONTENT_URI, rowId)

    /**
     * [link] (`rensi://open?…`) as an intent URI with the component fixed to
     * [MainActivity]: the launcher then starts exactly this activity instead of
     * resolving the scheme, which any other app could also claim.
     */
    private fun explicitUri(link: String): Uri {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(link))
            .setComponent(ComponentName(context, MainActivity::class.java))
        return Uri.parse(intent.toUri(Intent.URI_INTENT_SCHEME))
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
