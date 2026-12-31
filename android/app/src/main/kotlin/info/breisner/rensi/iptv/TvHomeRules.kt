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

    private val posterName = Regex("[0-9a-f]{40}\\.(jpg|png)")

    /** Whether [segments] is the path of a poster of ours and nothing else. */
    fun isPosterPath(segments: List<String>): Boolean =
        segments.size == 1 && posterName.matches(segments[0])
}

/**
 * What may no longer be on the home screen: the cards of some [categories]
 * (hidden, or behind the parental PIN), of a deleted [playlist], or of titles
 * whose history was deleted: all of them, or those with one of [resumeKeys] as
 * `id` or `about`. With [everything], all of it: no playlist is open. What the
 * user removed by hand stays so, for when it is opened again.
 */
class TvHomeWithdrawal(
    private val categories: Set<String> = emptySet(),
    private val playlist: String? = null,
    val allResume: Boolean = false,
    private val resumeKeys: Set<String> = emptySet(),
    private val everything: Boolean = false,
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
        val isResume = (card["id"] as? String)?.startsWith(RESUME_PREFIX) == true
        return isResume &&
            (allResume || card["id"] in resumeKeys || card["about"] in resumeKeys)
    }

    companion object {
        const val RESUME_PREFIX = "wn:"
    }
}

/**
 * All that should be on the home screen, as Dart last sent it. Kept on disk
 * ([TvHomeKeeper]) so that it can be put back, or a part of it withdrawn,
 * without Flutter running. Immutable.
 */
class TvHomeSnapshot(
    val rows: Map<String, Row> = emptyMap(),
    val watchNext: List<Map<String, Any?>> = emptyList(),
) {
    class Row(
        val name: String,
        val appLink: String,
        val replaces: List<String>,
        val programs: List<Map<String, Any?>>,
    )

    fun withRow(key: String, row: Row) =
        TvHomeSnapshot(rows - row.replaces.toSet() + (key to row), watchNext)

    fun withoutRows(keys: Collection<String>) = TvHomeSnapshot(rows - keys.toSet(), watchNext)

    fun withWatchNext(items: List<Map<String, Any?>>) = TvHomeSnapshot(rows, items)

    /** Without the cards of [withdrawal]; a row left without cards goes. */
    fun without(withdrawal: TvHomeWithdrawal) = TvHomeSnapshot(
        rows.mapValues { (_, row) ->
            Row(row.name, row.appLink, row.replaces, row.programs.filterNot(withdrawal::covers))
        }.filterValues { it.programs.isNotEmpty() },
        watchNext.filterNot(withdrawal::covers),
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
        .toString()

    companion object {
        private const val VERSION = 1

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
                TvHomeSnapshot(rows, cardsFrom(root.getJSONArray("watchNext")))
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
