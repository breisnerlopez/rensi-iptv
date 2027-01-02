package info.breisner.rensi.iptv

import org.json.JSONArray
import org.json.JSONObject

/**
 * The decisions of [TvHomePublisher], without any Android in them so that they
 * can be tested on the JVM.
 */
object TvHomeRules {
    /** The rows this version publishes (see TvHomeRow in Dart). */
    val ROW_KEYS = listOf(
        "rensi.home", "rensi.resume", "rensi.movies", "rensi.series", "rensi.live",
    )

    class Row(val id: Long, val key: String?, val browsable: Boolean)

    /** The row to write to (null: create it) and those to delete. */
    class RowChoice(val target: Long?, val delete: List<Long>)

    /**
     * Which of the app's [rows] becomes [key]. If there is none yet, one of
     * those it [replaces] is adopted: the visible one if any, else the oldest,
     * which is the app's default row. Besides the ones it replaces, rows left by
     * older versions, which nobody would ever update again, and accidental
     * copies of this one are deleted.
     */
    fun chooseRow(rows: List<Row>, key: String, replaces: List<String>): RowChoice {
        val same = rows.filter { it.key == key }
        val replaced = rows.filter {
            it.key != key && (it.key in replaces || it.key !in ROW_KEYS)
        }
        val target = same.firstOrNull()
            ?: replaced.sortedBy { it.id }
                .let { l -> l.firstOrNull { it.browsable } ?: l.firstOrNull() }
        return RowChoice(
            target?.id,
            (replaced + same).map { it.id }.filter { it != target?.id },
        )
    }

    /**
     * How long to wait before trying again what has failed, after [failed]
     * retries in a row that did too: 5, 10, 20, 40 and 60 minutes. Null: no
     * more. A TV whose provider always fails would otherwise start the app
     * every few minutes for ever.
     */
    fun retryDelayMinutes(failed: Int): Long? =
        if (failed in 0..4) minOf(5L shl failed, 60L) else null

    enum class CardAction {
        INSERT,
        UPDATE,

        /** Nothing about it changed: not written, the launcher would redraw it. */
        UNCHANGED,

        /** The user removed it on the launcher and has not watched it since. */
        STAY_REMOVED,

        /** Removed, but watched afterwards. A new entry is needed: an app can't
         *  make a removed one visible again. */
        REPLACE,
    }

    /**
     * What to do with a card that is wanted. [exists] and [browsable] describe
     * the entry the provider already has, [storedEngaged] when its title was last
     * watched according to it, and [same] whether it says what is wanted.
     */
    fun cardAction(
        exists: Boolean,
        browsable: Boolean,
        storedEngaged: Long,
        engaged: Long,
        same: Boolean,
    ): CardAction = when {
        !exists -> CardAction.INSERT
        !browsable && engaged <= storedEngaged -> CardAction.STAY_REMOVED
        !browsable -> CardAction.REPLACE
        same -> CardAction.UNCHANGED
        else -> CardAction.UPDATE
    }

    // How shared_preferences stores a list of texts, now and formerly.
    private const val LIST = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu"

    /** The list in a preference of Dart's; null if it can't be read. */
    fun stringList(raw: Any?): List<String>? = try {
        when {
            raw == null -> emptyList()
            raw !is String || !raw.startsWith(LIST) -> null
            raw.startsWith("$LIST!") ->
                JSONArray(raw.substring(LIST.length + 1)).let { a -> List(a.length()) { a.getString(it) } }
            else ->
                java.io.ObjectInputStream(
                    java.util.Base64.getMimeDecoder().decode(raw.substring(LIST.length))
                        .inputStream(),
                ).use { (it.readObject() as List<*>).map { text -> text as String } }
        }
    } catch (_: Exception) {
        null
    }

    /**
     * Whether the whole app is behind its PIN, when nothing at all may be on the
     * home screen. Dart says so in `tv_home_app_locked` every time it looks
     * (TvHomeService.homeScreenLocked). A version that did not write it yet,
     * right after being updated, is judged by what the PIN also protects
     * (`parental_scope`): the PIN itself can't be read from here, and showing
     * nothing until the app is opened is the safe mistake.
     */
    fun appLocked(prefs: Map<String, Any?>): Boolean =
        when (val said = prefs["flutter.tv_home_app_locked"]) {
            is Boolean -> said
            else -> stringList(prefs["flutter.parental_scope"])?.contains("app") ?: true
        }

    /**
     * The channels hidden or locked one by one, by playlist: `{playlist: [key]}`
     * in each of [raws] (LiveRules in Dart). Null if one can't be read.
     */
    fun channels(vararg raws: Any?): Map<String, Set<String>>? {
        val out = HashMap<String, MutableSet<String>>()
        try {
            for (raw in raws) {
                if (raw == null) continue
                val all = JSONObject(raw as String)
                for (playlist in all.keys()) {
                    // Anything else than a list of texts is not what Dart
                    // writes: a lock could be in what is not understood.
                    val keys = all.optJSONArray(playlist) ?: return null
                    val set = out.getOrPut(playlist) { HashSet() }
                    for (i in 0 until keys.length()) {
                        set.add(keys.opt(i) as? String ?: return null)
                    }
                }
            }
        } catch (_: Exception) {
            return null
        }
        return out
    }

    /**
     * What Dart's preferences [prefs] forbid right now, for when it is not running
     * to say it: hidden and locked categories and channels, and all if the app is
     * behind its PIN ([appLocked]), no playlist is open or they can't be read.
     * Also the channel cards of an older version that can't be matched with a
     * lock (TvHomeWithdrawal.unkeyedChannels): every time, not only right after
     * the update, which may not get to finish.
     */
    fun forbidden(prefs: Map<String, Any?>): TvHomeWithdrawal {
        val hidden = stringList(prefs["flutter.hidden_categories"])
        val locked = stringList(prefs["flutter.locked_categories"])
        val channels = channels(
            prefs["flutter.live_hidden_channels"],
            prefs["flutter.live_locked_channels"],
        )
        return if (hidden == null || locked == null || channels == null ||
            prefs["flutter.last_playlist"] == null || appLocked(prefs)
        ) {
            TvHomeWithdrawal(everything = true)
        } else {
            TvHomeWithdrawal(
                categories = (hidden + locked).toSet(),
                channels = channels,
                unkeyedChannels = true,
            )
        }
    }

    /**
     * What to leave on record and on the home screen when the cards are put
     * back without Dart (TvHomeKeeper.republish): [recorded] without what
     * [prefs] forbid. Null: nothing to do. Without a record (none yet, one that
     * can't be read, or of another version) there is nothing to put back, but
     * if all is forbidden whatever is on screen still has to go: an empty one.
     */
    fun republished(recorded: TvHomeSnapshot?, prefs: Map<String, Any?>): TvHomeSnapshot? {
        val forbidden = forbidden(prefs)
        if (recorded == null) return if (forbidden.everything) TvHomeSnapshot() else null
        // Not marked as closed: only what is opened next could undo it.
        return recorded.without(forbidden).let {
            TvHomeSnapshot(it.rows, it.watchNext, it.deleted, recorded.closed)
        }
    }

    private val posterName = Regex("[0-9a-f]{40}\\.(jpg|png)")

    /** Whether [segments] is the path of a poster of ours and nothing else. */
    fun isPosterPath(segments: List<String>): Boolean =
        segments.size == 1 && posterName.matches(segments[0])
}

/**
 * What may no longer be on the home screen: the cards of some [categories]
 * (hidden, or behind the parental PIN), some [channels] by playlist (the same,
 * one by one), of a deleted [playlist], or of titles whose history was deleted:
 * all of them, or those with one of [resumeKeys] as `id` or `about`. With [everything], all of it: no playlist is open. What the
 * user removed by hand stays so, for when it is opened again.
 */
class TvHomeWithdrawal(
    private val categories: Set<String> = emptySet(),
    val playlist: String? = null,
    val allResume: Boolean = false,
    private val resumeKeys: Set<String> = emptySet(),
    val everything: Boolean = false,
    private val channels: Map<String, Set<String>> = emptyMap(),
    /** The channel cards that do not say which channel they are (`channel`),
     *  those of a version older than the locks by channel, go until the app
     *  publishes them again if nobody can tell whether one of them is hidden
     *  or locked. That is only so in a playlist with a channel
     *  in [channels] known by something other than what follows in the id of
     *  a card ([isM3uKey]). In any other playlist they stay: the update must
     *  not empty a row that was fine. */
    private val unkeyedChannels: Boolean = false,
) {
    /** The marks of what the user removed by hand that must go too, by the
     *  start of their id: they carry titles, and there is nothing left they
     *  could apply to. Null: none. */
    val forgets: String? get() = when {
        allResume -> RESUME_PREFIX
        playlist != null -> "$RESUME_PREFIX$playlist:"
        else -> null
    }

    fun covers(card: Map<String, Any?>): Boolean {
        if (everything) return true
        if (card["category"] in categories) return true
        if (playlist != null && card["playlist"] == playlist) return true
        if (channelOf(card) in channels[card["playlist"]].orEmpty()) return true
        if (unkeyedChannels && card["channel"] == null &&
            (card["id"] as? String)?.startsWith(LIVE_PREFIX) == true &&
            channels[card["playlist"]].orEmpty().any { isM3uKey(it) }
        ) {
            return true
        }
        val isResume = (card["id"] as? String)?.startsWith(RESUME_PREFIX) == true
        return isResume &&
            (allResume || card["id"] in resumeKeys || card["about"] in resumeKeys)
    }

    companion object {
        const val RESUME_PREFIX = "wn:"
        private const val LIVE_PREFIX = "live:"

        /** Whether [key] is how a channel of an M3U playlist is known
         *  (`tvg-id|name`, EpgChannelRef.m3uKey in Dart), which the id of its
         *  card does not say. One of an Xtream playlist is its number. */
        fun isM3uKey(key: String): Boolean = '|' in key

        /** The key of the channel of [card] (`channel`), null if it is not one.
         *  Cards of an older version do not say it: in an Xtream playlist it
         *  is what follows in their id. */
        fun channelOf(card: Map<String, Any?>): String? =
            card["channel"] as? String
                ?: (card["id"] as? String)?.takeIf { it.startsWith(LIVE_PREFIX) }
                    ?.substring(LIVE_PREFIX.length)
    }
}

/**
 * All that should be on the home screen, as Dart last sent it. Kept on disk
 * ([TvHomeKeeper]) so that it can be put back, or a part of it withdrawn,
 * without Flutter running. Immutable.
 *
 * It also remembers what may not be there: the cards of [deleted] playlists and,
 * once [closed], any. Dart may still be in the middle of publishing them. Both
 * end when a playlist is [opened].
 */
class TvHomeSnapshot(
    val rows: Map<String, Row> = emptyMap(),
    val watchNext: List<Map<String, Any?>> = emptyList(),
    val deleted: Set<String> = emptySet(),
    val closed: Boolean = false,
) {
    class Row(
        val name: String,
        val appLink: String,
        val replaces: List<String>,
        val programs: List<Map<String, Any?>>,
    )

    private fun with(
        rows: Map<String, Row> = this.rows,
        watchNext: List<Map<String, Any?>> = this.watchNext,
    ) = TvHomeSnapshot(rows, watchNext, deleted, closed)

    /** Those of [cards] that may be published. */
    fun allowed(cards: List<Map<String, Any?>>) =
        if (closed) emptyList() else cards.filter { it["playlist"] !in deleted }

    fun withRow(key: String, row: Row) = with(
        rows = rows - row.replaces.toSet() +
            (key to Row(row.name, row.appLink, row.replaces, allowed(row.programs))),
    )

    fun withoutRows(keys: Collection<String>) = with(rows = rows - keys.toSet())

    fun withWatchNext(items: List<Map<String, Any?>>) = with(watchNext = allowed(items))

    /** [playlist] is on screen: nothing said about it before counts. */
    fun opened(playlist: String) = TvHomeSnapshot(rows, watchNext, deleted - playlist, false)

    /** Without the cards of [withdrawal]; a row left without cards goes. */
    fun without(withdrawal: TvHomeWithdrawal) = TvHomeSnapshot(
        rows.mapValues { (_, row) ->
            Row(row.name, row.appLink, row.replaces, row.programs.filterNot(withdrawal::covers))
        }.filterValues { it.programs.isNotEmpty() },
        watchNext.filterNot(withdrawal::covers),
        // The last ones are enough: it is about what is being published now.
        (deleted - setOfNotNull(withdrawal.playlist) + setOfNotNull(withdrawal.playlist))
            .toList().takeLast(MAX_DELETED).toSet(),
        closed || withdrawal.everything,
    )

    fun toJson(): String = JSONObject()
        .put("version", VERSION)
        .put(
            "rows",
            JSONObject().also { all ->
                for ((key, row) in rows) {
                    all.put(
                        key,
                        JSONObject()
                            .put("name", row.name)
                            .put("appLink", row.appLink)
                            .put("replaces", JSONArray(row.replaces))
                            .put("programs", cardsToJson(row.programs)),
                    )
                }
            },
        )
        .put("watchNext", cardsToJson(watchNext))
        .put("deleted", JSONArray(deleted.toList()))
        .put("closed", closed)
        .toString()

    companion object {
        private const val VERSION = 1
        private const val MAX_DELETED = 50

        /** Null for anything but a snapshot written by this version. */
        fun parse(json: String): TvHomeSnapshot? = try {
            val root = JSONObject(json)
            if (root.optInt("version") != VERSION) {
                null
            } else {
                val rows = LinkedHashMap<String, Row>()
                val all = root.getJSONObject("rows")
                for (key in all.keys()) {
                    val row = all.getJSONObject(key)
                    val replaces = row.getJSONArray("replaces")
                    rows[key] = Row(
                        row.getString("name"),
                        row.getString("appLink"),
                        List(replaces.length()) { replaces.getString(it) },
                        cardsFrom(row.getJSONArray("programs")),
                    )
                }
                // Not in those of older versions.
                val deleted = root.optJSONArray("deleted") ?: JSONArray()
                TvHomeSnapshot(
                    rows,
                    cardsFrom(root.getJSONArray("watchNext")),
                    List(deleted.length()) { deleted.getString(it) }.toSet(),
                    root.optBoolean("closed"),
                )
            }
        } catch (_: Exception) {
            null
        }

        // Cards are flat: texts, numbers and booleans. A null is left out,
        // which reads back the same.
        private fun cardsToJson(cards: List<Map<String, Any?>>) = JSONArray().also { array ->
            for (card in cards) {
                val json = JSONObject()
                for ((key, value) in card) if (value != null) json.put(key, value)
                array.put(json)
            }
        }

        private fun cardsFrom(array: JSONArray): List<Map<String, Any?>> =
            List(array.length()) { i ->
                val json = array.getJSONObject(i)
                json.keys().asSequence().associateWith { json.get(it) }
            }
    }
}
