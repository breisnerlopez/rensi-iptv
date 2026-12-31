package info.breisner.rensi.iptv

import android.content.ComponentName
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import android.os.Build
import androidx.tvprovider.media.tv.Channel
import androidx.tvprovider.media.tv.ChannelLogoUtils
import androidx.tvprovider.media.tv.PreviewProgram
import androidx.tvprovider.media.tv.TvContractCompat
import androidx.tvprovider.media.tv.WatchNextProgram
import info.breisner.rensi.iptv.TvHomeRules.CardAction

/**
 * Publishes Rensi's content on the Android TV / Google TV home screen:
 *
 *  - *preview channels* (rows) filled with poster cards that deep-link back
 *    into the app: one per section the user enabled on the Android TV launcher,
 *    a single mixed one on Google TV, which only shows one per app, and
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
     * The home app in use, which decides how the rows are shown (Dart maps it
     * to a behaviour). Null when it can't be told.
     */
    fun launcherPackage(): String? {
        val pm = context.packageManager
        val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        val current = pm.resolveActivity(home, PackageManager.MATCH_DEFAULT_ONLY)
            ?.activityInfo?.packageName
        // "android" is the chooser: several home apps and none by default.
        if (current != null && current != "android") return current
        return listOf(GOOGLE_TV_LAUNCHER, ANDROID_TV_LAUNCHER).firstOrNull {
            try {
                pm.getApplicationInfo(it, 0).enabled
            } catch (_: PackageManager.NameNotFoundException) {
                false
            }
        }
    }

    /**
     * Creates or updates the row identified by [key] and replaces its cards
     * with [programs]. Returns the number of cards published.
     *
     * [replaces] are the keys of rows this one takes the place of (the launcher
     * in use changed, or the app was updated). If [key] does not exist yet, one
     * of them is renamed instead of creating a row: the first row of an app is
     * the only one shown without asking, and deleting it forfeits that for good.
     * The remaining ones are deleted.
     */
    fun syncChannel(
        key: String,
        name: String,
        appLink: String,
        programs: List<Map<String, Any?>>,
        replaces: List<String> = emptyList(),
    ): Int {
        if (!isSupported()) return 0
        val resolver = context.contentResolver
        val choice = TvHomeRules.chooseRow(
            ownChannels().map { TvHomeRules.Row(it.id, it.key, it.browsable) }, key, replaces,
        )
        var channelId = choice.target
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
            } catch (e: Exception) {
                // Some launchers reject the request; the row still exists and the
                // user can enable it from the launcher's channel settings.
                recordError("requestChannelBrowsable", e)
            }
        } else {
            resolver.update(TvContractCompat.buildChannelUri(channelId), values, null, null)
        }
        for (id in choice.delete) {
            resolver.delete(TvContractCompat.buildChannelUri(id), null, null)
        }

        return syncPrograms(channelId, programs)
    }

    /**
     * Brings the cards of a row in line with [programs], touching only what
     * changed: the launcher redraws the row at every write.
     *
     * A card the user removed on the launcher stays in the provider with
     * `browsable = 0`. It is kept as a marker and not published again, unless
     * its title was watched after that (`lastEngagementMs`).
     */
    private fun syncPrograms(channelId: Long, programs: List<Map<String, Any?>>): Int {
        val resolver = context.contentResolver

        class Existing(
            val rowId: Long,
            val browsable: Boolean,
            val engaged: Long,
            val signature: Long,
        )
        val existing = HashMap<String, Existing>()
        val stale = ArrayList<Long>()
        resolver.query(
            TvContractCompat.buildPreviewProgramsUriForChannel(channelId),
            arrayOf(
                TvContractCompat.PreviewPrograms._ID,
                TvContractCompat.PreviewPrograms.COLUMN_INTERNAL_PROVIDER_ID,
                TvContractCompat.PreviewPrograms.COLUMN_BROWSABLE,
                TvContractCompat.PreviewPrograms.COLUMN_INTERNAL_PROVIDER_FLAG1,
                TvContractCompat.PreviewPrograms.COLUMN_INTERNAL_PROVIDER_FLAG2,
            ),
            null, null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                val id = c.getString(1)
                if (id == null || existing.containsKey(id)) {
                    stale.add(c.getLong(0))
                } else {
                    existing[id] =
                        Existing(c.getLong(0), c.getInt(2) != 0, c.getLong(3), c.getLong(4))
                }
            }
        }

        var published = 0
        for ((index, p) in programs.withIndex()) {
            val title = p["title"] as? String ?: continue
            val link = p["link"] as? String ?: continue
            val id = p["id"] as? String ?: continue
            val type = p["type"] as? String
            val poster = posterOf(p)
            val engaged = (p["lastEngagementMs"] as? Number)?.toLong() ?: 0L
            // Higher weight sorts first: keep the order Dart sent.
            val weight = programs.size - index
            val signature = listOf(
                CARD_FORMAT, title, link, type, poster, weight, engaged, p["description"],
                p["episodeTitle"], p["season"], p["episode"], p["positionMs"], p["durationMs"],
                contentIdOf(p, id),
            ).hashCode().toLong()
            val current = existing.remove(id)
            val action = TvHomeRules.cardAction(
                exists = current != null,
                browsable = current?.browsable ?: false,
                storedEngaged = current?.engaged ?: 0L,
                engaged = engaged,
                same = current?.signature == signature,
            )
            when (action) {
                CardAction.STAY_REMOVED -> continue
                CardAction.UNCHANGED -> {
                    published++
                    continue
                }
                CardAction.REPLACE -> current?.let {
                    resolver.delete(previewUri(it.rowId), null, null)
                }
                else -> {}
            }
            val builder = PreviewProgram.Builder()
                .setChannelId(channelId)
                .setType(previewType(type))
                .setTitle(title)
                .setDescription((p["description"] as? String).orEmpty())
                .setIntentUri(explicitUri(link))
                .setInternalProviderId(id)
                .setContentId(contentIdOf(p, id))
                .setWeight(weight)
                .setLive(type == "live")
                .setInternalProviderFlag1(engaged)
                .setInternalProviderFlag2(signature)
            (p["episodeTitle"] as? String)?.takeIf { it.isNotBlank() }
                ?.let { builder.setEpisodeTitle(it) }
            (p["season"] as? Number)?.let { builder.setSeasonNumber(it.toInt()) }
            (p["episode"] as? Number)?.let { builder.setEpisodeNumber(it.toInt()) }
            val duration = (p["durationMs"] as? Number)?.toInt() ?: 0
            if (duration > 0) {
                builder.setDurationMillis(duration)
                builder.setLastPlaybackPositionMillis(
                    ((p["positionMs"] as? Number)?.toInt() ?: 0).coerceIn(0, duration),
                )
            }
            poster?.let {
                builder.setPosterArtUri(it)
                builder.setPosterArtAspectRatio(aspectRatioOf(it, type))
            }
            // One rejected card must not take the rest of the row with it.
            try {
                val values = builder.build().toContentValues()
                val written = if (current != null && action == CardAction.UPDATE) {
                    resolver.update(previewUri(current.rowId), values, null, null) > 0
                } else {
                    resolver.insert(TvContractCompat.PreviewPrograms.CONTENT_URI, values) != null
                }
                if (written) published++ else recordError("writePreviewProgram", null)
            } catch (e: Exception) {
                recordError("writePreviewProgram", e)
            }
        }
        for (gone in existing.values) if (gone.browsable) stale.add(gone.rowId)
        for (rowId in stale) resolver.delete(previewUri(rowId), null, null)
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
     * Empties the row identified by [key], and those it [replaces], but keeps
     * the rows themselves (and with them the user's decision to show them): the
     * launcher does not display a row without cards. Never creates a row.
     */
    fun clearChannel(key: String, replaces: List<String> = emptyList()): Boolean {
        if (!isSupported()) return false
        val rows = ownChannels().filter { it.key == key || it.key in replaces }
        for (row in rows) {
            context.contentResolver.delete(
                TvContractCompat.buildPreviewProgramsUriForChannel(row.id), null, null,
            )
        }
        return rows.isNotEmpty()
    }

    /**
     * Forgets the titles left unfinished that the user removed on the launcher,
     * from the rows and from Watch Next, if their id starts with [prefix]: the
     * marks that keep them away (see [syncPrograms]) hold their names, which
     * must go with the history.
     */
    fun forgetRemovedResume(prefix: String) {
        val resolver = context.contentResolver
        fun removed(from: Uri, id: String, key: String, browsable: String): List<Long> {
            val gone = ArrayList<Long>()
            resolver.query(from, arrayOf(id, key, browsable), null, null, null)?.use { c ->
                while (c.moveToNext()) {
                    if (c.getInt(2) == 0 && c.getString(1)?.startsWith(prefix) == true) {
                        gone.add(c.getLong(0))
                    }
                }
            }
            return gone
        }
        for (row in ownChannels()) {
            val marks = removed(
                TvContractCompat.buildPreviewProgramsUriForChannel(row.id),
                TvContractCompat.PreviewPrograms._ID,
                TvContractCompat.PreviewPrograms.COLUMN_INTERNAL_PROVIDER_ID,
                TvContractCompat.PreviewPrograms.COLUMN_BROWSABLE,
            )
            for (id in marks) resolver.delete(previewUri(id), null, null)
        }
        val marks = removed(
            TvContractCompat.WatchNextPrograms.CONTENT_URI,
            TvContractCompat.WatchNextPrograms._ID,
            TvContractCompat.WatchNextPrograms.COLUMN_INTERNAL_PROVIDER_ID,
            TvContractCompat.WatchNextPrograms.COLUMN_BROWSABLE,
        )
        for (id in marks) resolver.delete(watchNextUri(id), null, null)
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

    /** The app that answers [browsableRequestIntent], or null if none does. */
    private fun browsableRequestHandler(): String? = context.packageManager
        .resolveActivity(
            Intent(TvContractCompat.ACTION_REQUEST_CHANNEL_BROWSABLE),
            PackageManager.MATCH_DEFAULT_ONLY,
        )?.activityInfo?.packageName

    /**
     * Whether the provider has the row [key] marked as shown. The mark is set by
     * the launcher; Google TV's shows a row without ever setting it.
     */
    fun isChannelBrowsable(key: String): Boolean =
        isSupported() && ownChannels().any { it.key == key && it.browsable }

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

        class Existing(
            val rowId: Long,
            val browsable: Boolean,
            val engaged: Long,
            val poster: String?,
            val contentId: String?,
        )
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
                TvContractCompat.WatchNextPrograms.COLUMN_POSTER_ART_URI,
                TvContractCompat.WatchNextPrograms.COLUMN_CONTENT_ID,
            ),
            null, null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                val rowId = c.getLong(0)
                val id = c.getString(1)
                if (id == null || existing.containsKey(id)) {
                    unmatched.add(rowId)
                } else {
                    existing[id] = Existing(
                        rowId, c.getInt(2) != 0, c.getLong(3), c.getString(4), c.getString(5),
                    )
                }
            }
        }

        val outcome = LinkedHashMap<String, String>()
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
            val poster = posterOf(p)
            val action = TvHomeRules.cardAction(
                exists = current != null,
                browsable = current?.browsable ?: false,
                storedEngaged = current?.engaged ?: 0L,
                engaged = engaged,
                // Only the title just watched is rewritten (Google's guideline).
                same = current != null && engaged == current.engaged &&
                    current.poster == poster?.toString() && current.contentId == contentIdOf(p, id),
            )
            when (action) {
                CardAction.STAY_REMOVED -> {
                    outcome[id] = "removedByUser"
                    continue
                }
                CardAction.UNCHANGED -> {
                    outcome[id] = "unchanged"
                    published++
                    continue
                }
                CardAction.REPLACE -> current?.let {
                    resolver.delete(watchNextUri(it.rowId), null, null)
                }
                else -> {}
            }
            val builder = WatchNextProgram.Builder()
                .setType(previewType(type))
                .setWatchNextType(
                    if (p["next"] == true) {
                        TvContractCompat.WatchNextPrograms.WATCH_NEXT_TYPE_NEXT
                    } else {
                        TvContractCompat.WatchNextPrograms.WATCH_NEXT_TYPE_CONTINUE
                    },
                )
                .setLastEngagementTimeUtcMillis(engaged)
                .setTitle(title)
                .setIntentUri(explicitUri(link))
                .setInternalProviderId(id)
                .setContentId(contentIdOf(p, id))
            (p["episodeTitle"] as? String)?.takeIf { it.isNotBlank() }
                ?.let { builder.setEpisodeTitle(it) }
            (p["season"] as? Number)?.let { builder.setSeasonNumber(it.toInt()) }
            (p["episode"] as? Number)?.let { builder.setEpisodeNumber(it.toInt()) }
            if (duration > 0) {
                builder.setDurationMillis(duration)
                builder.setLastPlaybackPositionMillis(position.coerceIn(0, duration))
            }
            (p["description"] as? String)?.takeIf { it.isNotBlank() }
                ?.let { builder.setDescription(it) }
            poster?.let {
                builder.setPosterArtUri(it)
                builder.setPosterArtAspectRatio(aspectRatioOf(it, type))
            }
            val values = builder.build().toContentValues()
            try {
                val update = action == CardAction.UPDATE
                val written = if (current != null && update) {
                    resolver.update(watchNextUri(current.rowId), values, null, null) > 0
                } else {
                    resolver.insert(TvContractCompat.WatchNextPrograms.CONTENT_URI, values) != null
                }
                if (written) published++ else recordError("writeWatchNext", null)
                outcome[id] = when {
                    !written -> "rejected"
                    update -> "updated"
                    else -> "inserted"
                }
            } catch (e: Exception) {
                recordError("writeWatchNext", e)
                outcome[id] = e.javaClass.simpleName
            }
        }
        lastWatchNext = outcome

        for (stale in existing.values) {
            if (stale.browsable) resolver.delete(watchNextUri(stale.rowId), null, null)
        }
        for (rowId in unmatched) {
            resolver.delete(watchNextUri(rowId), null, null)
        }
        return published
    }

    /**
     * What is currently published, for the settings screen and its diagnostics:
     *
     *  - `launcher`, and `requestHandler`: who would show the "add this row?"
     *    dialog, if anybody;
     *  - `channels`, `browsable`, `cards`: per row key, the number of cards, the
     *    launcher's mark (see [isChannelBrowsable]) and the cards per type;
     *  - `watchNext`: entries the user has not removed; `watchNextRows`: all of
     *    them with their fields except the title (the report can be shared); `watchNextResult`: what the last sync did;
     *  - `errors`: last failure per operation; `posters`: the image cache.
     */
    fun status(): Map<String, Any?> {
        if (!isSupported()) return mapOf("supported" to false)
        val channels = HashMap<String, Int>()
        val browsable = HashMap<String, Boolean>()
        val cards = HashMap<String, Map<String, Int>>()
        val detail = ArrayList<Map<String, Any?>>()
        for (row in ownChannels()) {
            val types = HashMap<String, Int>()
            val posters = HashMap<String, Int>()
            var count = 0
            context.contentResolver.query(
                TvContractCompat.buildPreviewProgramsUriForChannel(row.id),
                arrayOf(
                    TvContractCompat.PreviewPrograms.COLUMN_INTERNAL_PROVIDER_ID,
                    TvContractCompat.PreviewPrograms.COLUMN_POSTER_ART_URI,
                    TvContractCompat.PreviewPrograms.COLUMN_BROWSABLE,
                ),
                null, null, null,
            )?.use { c ->
                while (c.moveToNext()) {
                    // Removed by the user on the launcher: only a marker.
                    if (c.getInt(2) == 0) continue
                    count++
                    // Ids are "<type>:<stream id>".
                    val type = c.getString(0)?.substringBefore(':') ?: "?"
                    types[type] = (types[type] ?: 0) + 1
                    val scheme = posterScheme(c.getString(1))
                    posters[scheme] = (posters[scheme] ?: 0) + 1
                }
            }
            detail.add(
                mapOf(
                    "id" to row.id,
                    "key" to row.key,
                    "name" to row.name,
                    "browsable" to row.browsable,
                    "programs" to count,
                    "posters" to posters,
                ),
            )
            val key = row.key ?: continue
            channels[key] = count
            browsable[key] = row.browsable
            cards[key] = types
        }
        val watchNext = watchNextRows()
        return mapOf(
            "supported" to true,
            "sdk" to Build.VERSION.SDK_INT,
            "launcher" to launcherPackage(),
            "requestHandler" to browsableRequestHandler(),
            "channels" to channels,
            "browsable" to browsable,
            "cards" to cards,
            "channelRows" to detail,
            "watchNext" to watchNext.count { it["browsable"] == true },
            "watchNextRows" to watchNext,
            "watchNextResult" to lastWatchNext,
            "errors" to HashMap(lastErrors),
            "posters" to TvPosterCache(context).status(),
        )
    }

    private fun watchNextRows(): List<Map<String, Any?>> {
        val rows = ArrayList<Map<String, Any?>>()
        context.contentResolver.query(
            TvContractCompat.WatchNextPrograms.CONTENT_URI,
            arrayOf(
                TvContractCompat.WatchNextPrograms._ID,
                TvContractCompat.WatchNextPrograms.COLUMN_INTERNAL_PROVIDER_ID,
                TvContractCompat.WatchNextPrograms.COLUMN_BROWSABLE,
                TvContractCompat.WatchNextPrograms.COLUMN_TYPE,
                TvContractCompat.WatchNextPrograms.COLUMN_WATCH_NEXT_TYPE,
                TvContractCompat.WatchNextPrograms.COLUMN_LAST_ENGAGEMENT_TIME_UTC_MILLIS,
                TvContractCompat.WatchNextPrograms.COLUMN_LAST_PLAYBACK_POSITION_MILLIS,
                TvContractCompat.WatchNextPrograms.COLUMN_DURATION_MILLIS,
                TvContractCompat.WatchNextPrograms.COLUMN_POSTER_ART_URI,
                TvContractCompat.WatchNextPrograms.COLUMN_INTENT_URI,
            ),
            null, null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                rows.add(
                    mapOf(
                        "id" to c.getLong(0),
                        "key" to c.getString(1),
                        "browsable" to (c.getInt(2) != 0),
                        "type" to c.getInt(3),
                        "watchNextType" to c.getInt(4),
                        "lastEngagementMs" to c.getLong(5),
                        "positionMs" to c.getLong(6),
                        "durationMs" to c.getLong(7),
                        "poster" to posterScheme(c.getString(8)),
                        "intent" to !c.getString(9).isNullOrEmpty(),
                    ),
                )
            }
        }
        return rows
    }

    private fun posterScheme(uri: String?): String =
        if (uri.isNullOrEmpty()) "none" else Uri.parse(uri).scheme ?: "none"

    private fun posterOf(p: Map<String, Any?>): Uri? = (p["poster"] as? String)
        ?.takeIf { it.startsWith("https://") || it.startsWith("content://") }
        ?.let { Uri.parse(it) }

    // Cards on record since an older version have none of their own.
    private fun contentIdOf(p: Map<String, Any?>, id: String): String =
        p["contentId"] as? String ?: id

    /** Measured on the cached file; by content type when it isn't ours. */
    private fun aspectRatioOf(poster: Uri, type: String?): Int =
        TvPosterCache.aspectRatioOf(context, poster)
            ?: if (type == "live") {
                TvContractCompat.PreviewPrograms.ASPECT_RATIO_1_1
            } else {
                TvContractCompat.PreviewPrograms.ASPECT_RATIO_MOVIE_POSTER
            }

    private fun previewUri(rowId: Long): Uri =
        ContentUris.withAppendedId(TvContractCompat.PreviewPrograms.CONTENT_URI, rowId)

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

    private class ChannelRow(
        val id: Long,
        val key: String?,
        val name: String?,
        val browsable: Boolean,
    )

    // Filtered here: apps may not pass a selection to the TV provider. The
    // package is compared because, with the listings permission, a query would
    // also return other apps' channels.
    private fun ownChannels(): List<ChannelRow> {
        val rows = ArrayList<ChannelRow>()
        context.contentResolver.query(
            TvContractCompat.Channels.CONTENT_URI,
            arrayOf(
                TvContractCompat.Channels._ID,
                TvContractCompat.Channels.COLUMN_INTERNAL_PROVIDER_ID,
                TvContractCompat.Channels.COLUMN_DISPLAY_NAME,
                TvContractCompat.Channels.COLUMN_BROWSABLE,
                TvContractCompat.Channels.COLUMN_PACKAGE_NAME,
            ),
            null, null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                if (c.getString(4) != context.packageName) continue
                rows.add(
                    ChannelRow(c.getLong(0), c.getString(1), c.getString(2), c.getInt(3) != 0),
                )
            }
        }
        return rows
    }

    private fun findChannelId(key: String): Long? =
        ownChannels().firstOrNull { it.key == key }?.id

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

    companion object {
        const val GOOGLE_TV_LAUNCHER = "com.google.android.apps.tv.launcherx"
        const val ANDROID_TV_LAUNCHER = "com.google.android.tvlauncher"

        /** Raise to have every card rewritten when what is stored changes. */
        private const val CARD_FORMAT = 1

        // Process-wide: the publisher is re-created with the activity.
        private val lastErrors = java.util.concurrent.ConcurrentHashMap<String, String>()

        @Volatile
        private var lastWatchNext: Map<String, String> = emptyMap()

        /**
         * Keeps the class of the last failure of [operation] (null: the provider
         * refused without throwing). Never the message: it can carry URIs.
         */
        fun recordError(operation: String, error: Throwable?) {
            val time = java.text.SimpleDateFormat("yyyy-MM-dd HH:mm:ss", java.util.Locale.US)
                .format(java.util.Date())
            lastErrors[operation] = "${error?.javaClass?.simpleName ?: "refused"} ($time)"
        }
    }
}
