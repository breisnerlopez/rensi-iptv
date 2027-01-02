package info.breisner.rensi.iptv

import info.breisner.rensi.iptv.TvHomeRules.CardAction
import info.breisner.rensi.iptv.TvHomeRules.Row
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TvHomeRulesTest {
    private val types = listOf("rensi.movies", "rensi.series", "rensi.live")

    @Test
    fun `the first row is created, an existing one is reused`() {
        val none = TvHomeRules.chooseRow(emptyList(), "rensi.home", types)
        assertNull(none.target)
        assertTrue(none.delete.isEmpty())

        val rows = listOf(Row(7, "rensi.home", false), Row(8, "rensi.movies", true))
        val reused = TvHomeRules.chooseRow(rows, "rensi.home", types)
        assertEquals(7L, reused.target)
        assertEquals(listOf(8L), reused.delete)
    }

    @Test
    fun `a replaced row is adopted, the visible one before the oldest`() {
        val hidden = listOf(Row(9, "rensi.live", false), Row(3, "rensi.movies", false))
        assertEquals(3L, TvHomeRules.chooseRow(hidden, "rensi.home", types).target)

        val visible = hidden + Row(12, "rensi.series", true)
        val choice = TvHomeRules.chooseRow(visible, "rensi.home", types)
        assertEquals(12L, choice.target)
        assertEquals(setOf(9L, 3L), choice.delete.toSet())
    }

    @Test
    fun `orphans and copies go, the other rows in use stay`() {
        val rows = listOf(
            Row(1, "rensi.movies", true),
            Row(2, "rensi.movies", false),
            Row(3, "rensi.series", false),
            Row(4, "old.version", false),
            Row(5, null, false),
        )
        val choice = TvHomeRules.chooseRow(rows, "rensi.movies", listOf("rensi.home"))
        assertEquals(1L, choice.target)
        assertEquals(setOf(2L, 4L, 5L), choice.delete.toSet())
    }

    @Test
    fun `a card removed by the user only comes back if watched afterwards`() {
        fun removed(engaged: Long) =
            TvHomeRules.cardAction(true, false, storedEngaged = 100, engaged = engaged, same = true)
        assertEquals(CardAction.STAY_REMOVED, removed(100))
        assertEquals(CardAction.STAY_REMOVED, removed(0))
        assertEquals(CardAction.REPLACE, removed(101))
    }

    @Test
    fun `a card is only written when it says something new`() {
        assertEquals(CardAction.INSERT, TvHomeRules.cardAction(false, false, 0, 0, false))
        assertEquals(CardAction.UNCHANGED, TvHomeRules.cardAction(true, true, 5, 5, true))
        assertEquals(CardAction.UPDATE, TvHomeRules.cardAction(true, true, 5, 9, false))
    }

    @Test
    fun `a failure is retried less and less often, and not for ever`() {
        assertEquals(
            listOf(5L, 10L, 20L, 40L, 60L, null, null),
            (0..6).map(TvHomeRules::retryDelayMinutes),
        )
    }

    @Test
    fun `only the name of a poster is a poster`() {
        val name = "0123456789abcdef0123456789abcdef01234567"
        assertTrue(TvHomeRules.isPosterPath(listOf("$name.jpg")))
        assertTrue(TvHomeRules.isPosterPath(listOf("$name.png")))
        for (bad in listOf(
            emptyList(),
            listOf("..", "$name.jpg"),
            listOf("../$name.jpg"),
            listOf("$name.jpg/.."),
            listOf("$name.tmp"),
            listOf("$name.jpg\n"),
            listOf("tvhome_snapshot.json"),
        )) {
            assertFalse("$bad", TvHomeRules.isPosterPath(bad))
        }
    }

    // ── What is on record ────────────────────────────────────────────────────

    private fun card(id: String, category: String? = "1", playlist: String = "a", about: String? = null) =
        mapOf(
            "id" to id, "title" to "T «$id»", "category" to category, "playlist" to playlist,
            "about" to about, "lastEngagementMs" to 1_798_697_460_658L, "season" to 2, "next" to true,
        )

    private fun row(vararg cards: Map<String, Any?>) =
        TvHomeSnapshot.Row("Rensi", "rensi://open", types, cards.toList())

    private fun ids(cards: List<Map<String, Any?>>) = cards.map { it["id"] }

    @Test
    fun `it survives being written and read`() {
        val saved = TvHomeSnapshot()
            .withRow("rensi.home", row(card("movie:1"), card("movie:2", category = null)))
            .withWatchNext(listOf(card("wn:a:1")))
        val read = TvHomeSnapshot.parse(saved.toJson())!!
        val home = read.rows.getValue("rensi.home")
        assertEquals("Rensi", home.name)
        assertEquals(types, home.replaces)
        val first = home.programs[0]
        assertEquals("T «movie:1»", first["title"])
        assertEquals(1_798_697_460_658L, (first["lastEngagementMs"] as Number).toLong())
        assertEquals(2, (first["season"] as Number).toInt())
        assertEquals(true, first["next"])
        assertNull(home.programs[1]["category"])
        assertEquals(listOf("wn:a:1"), ids(read.watchNext))
        for (bad in listOf("", "{}", "[]", "{\"version\":99,\"rows\":{},\"watchNext\":[]}")) {
            assertNull(bad, TvHomeSnapshot.parse(bad))
        }
    }

    @Test
    fun `a row takes the place of those it replaces`() {
        val snapshot = TvHomeSnapshot()
            .withRow("rensi.movies", TvHomeSnapshot.Row("P", "l", listOf("rensi.home"), emptyList()))
            .withRow("rensi.home", row(card("movie:1")))
        assertEquals(setOf("rensi.home"), snapshot.rows.keys)
        assertTrue(snapshot.withoutRows(listOf("rensi.home")).rows.isEmpty())
    }

    @Test
    fun `a locked category goes from everywhere`() {
        val after = TvHomeSnapshot()
            .withRow("rensi.home", row(card("wn:a:9", "X"), card("movie:1"), card("movie:9", "X")))
            .withWatchNext(listOf(card("wn:a:9", "X"), card("wn:a:1")))
            .without(TvHomeWithdrawal(categories = setOf("X")))
        assertEquals(listOf("movie:1"), ids(after.rows.getValue("rensi.home").programs))
        assertEquals(listOf("wn:a:1"), ids(after.watchNext))
        // No category is not a category.
        val without = TvHomeWithdrawal(categories = setOf("X"))
        assertFalse(without.covers(card("movie:1", category = null)))
        assertNull(without.forgets)
    }

    @Test
    fun `a deleted playlist takes its cards, and only them`() {
        val withdrawal = TvHomeWithdrawal(playlist = "a")
        val after = TvHomeSnapshot()
            .withRow("rensi.home", row(card("movie:1"), card("wn:a:1")))
            .withWatchNext(listOf(card("wn:a:1"), card("wn:b:1", playlist = "b")))
            .without(withdrawal)
        // A row without cards is not on record: publishing clears it.
        assertTrue(after.rows.isEmpty())
        assertEquals(listOf("wn:b:1"), ids(after.watchNext))
        // What was removed by hand in another playlist stays removed.
        assertEquals("wn:a:", withdrawal.forgets)
        assertEquals("wn:", TvHomeWithdrawal(allResume = true).forgets)
    }

    @Test
    fun `without a playlist open nothing is left, but what was removed by hand is remembered`() {
        val withdrawal = TvHomeWithdrawal(everything = true)
        val after = TvHomeSnapshot()
            .withRow("rensi.home", row(card("movie:1"), card("wn:a:1")))
            .withWatchNext(listOf(card("wn:a:1")))
            .without(withdrawal)
        assertTrue(after.rows.isEmpty())
        assertTrue(after.watchNext.isEmpty())
        assertNull(withdrawal.forgets)
    }

    @Test
    fun `what arrives late for a deleted or closed playlist is refused until it is opened`() {
        val gone = TvHomeSnapshot().without(TvHomeWithdrawal(playlist = "a"))
        val saved = TvHomeSnapshot.parse(gone.toJson())!!
        val late = saved
            .withRow("rensi.movies", row(card("movie:1"), card("movie:2", playlist = "b")))
            .withWatchNext(listOf(card("wn:a:1")))
        assertEquals(listOf("movie:2"), ids(late.rows.getValue("rensi.movies").programs))
        assertTrue(late.watchNext.isEmpty())
        assertEquals(1, late.opened("a").allowed(listOf(card("movie:1"))).size)

        val closed = TvHomeSnapshot.parse(
            TvHomeSnapshot().without(TvHomeWithdrawal(everything = true)).toJson(),
        )!!
        assertTrue(closed.withWatchNext(listOf(card("wn:b:1", playlist = "b"))).watchNext.isEmpty())
        assertEquals(1, closed.opened("b").allowed(listOf(card("movie:1", playlist = "b"))).size)
        // From a version that did not know about this.
        val old = TvHomeSnapshot.parse("{\"version\":1,\"rows\":{},\"watchNext\":[]}")!!
        assertEquals(1, old.allowed(listOf(card("movie:1"))).size)
    }

    @Test
    fun `without Dart its preferences are still obeyed`() {
        val prefix = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu"
        val bytes = java.io.ByteArrayOutputStream()
        java.io.ObjectOutputStream(bytes).use { it.writeObject(arrayListOf("H")) }
        val former = prefix + java.util.Base64.getEncoder().encodeToString(bytes.toByteArray())
        val open = mapOf("flutter.last_playlist" to "a")
        fun left(prefs: Map<String, Any?>) = TvHomeSnapshot()
            .withRow("rensi.home", row(card("movie:1"), card("movie:9", "X"), card("movie:8", "H")))
            .without(TvHomeRules.forbidden(prefs)).rows["rensi.home"]?.programs.orEmpty().let(::ids)

        assertEquals(3, left(open).size)
        assertEquals(
            listOf("movie:1"),
            left(
                open + ("flutter.locked_categories" to "$prefix![\"X\"]") +
                    ("flutter.hidden_categories" to former),
            ),
        )
        // No playlist open, or locks that can't be read: better nothing.
        assertTrue(left(emptyMap()).isEmpty())
        assertTrue(left(open + ("flutter.locked_categories" to "?")).isEmpty())
    }

    @Test
    fun `with the app behind its PIN nothing is put back`() {
        val open = mapOf("flutter.last_playlist" to "a")
        val scope = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu![\"app\",\"settings\"]"
        val other = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu![\"settings\"]"
        fun all(prefs: Map<String, Any?>) = TvHomeRules.forbidden(prefs).everything

        assertFalse(all(open))
        assertFalse(all(open + ("flutter.parental_scope" to other)))
        // Just updated: Dart has not said yet whether there is a PIN.
        assertTrue(all(open + ("flutter.parental_scope" to scope)))
        assertTrue(all(open + ("flutter.parental_scope" to "?")))
        // What Dart says counts for more: a scope without a PIN protects nothing.
        assertFalse(
            all(open + ("flutter.parental_scope" to scope) + ("flutter.tv_home_app_locked" to false)),
        )
        assertTrue(all(open + ("flutter.tv_home_app_locked" to true)))

        val left = TvHomeSnapshot()
            .withRow("rensi.home", TvHomeSnapshot.Row("n", "l", emptyList(), listOf(mapOf("id" to "movie:1"))))
            .withWatchNext(listOf(mapOf("id" to "wn:a:1")))
            .without(TvHomeRules.forbidden(open + ("flutter.tv_home_app_locked" to true)))
        assertTrue(left.rows.isEmpty())
        assertTrue(left.watchNext.isEmpty())
    }

    @Test
    fun `a channel hidden or locked on its own leaves, in its playlist only`() {
        val open = mapOf("flutter.last_playlist" to "a")
        fun live(id: String, playlist: String, channel: String? = null): Map<String, Any?> =
            mapOf("id" to "live:$id", "playlist" to playlist, "channel" to channel)
        val cards = listOf(
            live("1", "a"), // an older card: known by its id
            live("2", "a", "2"),
            live("uuid", "a", "tvg|Name"),
            live("1", "b", "1"),
            mapOf("id" to "movie:1", "playlist" to "a"),
        )
        fun left(prefs: Map<String, Any?>) = TvHomeSnapshot()
            .withRow("rensi.home", TvHomeSnapshot.Row("n", "l", emptyList(), cards))
            .without(TvHomeRules.forbidden(prefs)).rows["rensi.home"]?.programs.orEmpty()
            .map { "${it["playlist"]}/${it["id"]}" }

        assertEquals(5, left(open).size)
        assertEquals(
            listOf("a/live:2", "b/live:1", "a/movie:1"),
            left(
                open + ("flutter.live_hidden_channels" to "{\"a\":[\"1\"]}") +
                    ("flutter.live_locked_channels" to "{\"a\":[\"tvg|Name\"],\"c\":[\"2\"]}"),
            ),
        )
        // Can't be read: better nothing.
        assertTrue(left(open + ("flutter.live_locked_channels" to "{")).isEmpty())

        // The same, said by Dart at the moment (MainActivity "withdraw").
        val now = TvHomeWithdrawal(channels = mapOf("a" to setOf("2")))
        assertTrue(now.covers(cards[1]))
        assertFalse(now.covers(cards[0]))
        assertFalse(now.covers(cards[4]))
    }

    // ── After an update, and when the TV starts ──────────────────────────────

    /** A card as 2.24.2 left it on record: a channel does not say which it is. */
    private fun old(id: String, playlist: String = "a", category: String? = "1"): Map<String, Any?> =
        mapOf("id" to id, "playlist" to playlist, "category" to category, "title" to "T")

    private val oldCards = listOf(
        old("wn:a:movie:7"), old("live:10"), old("live:11"), old("live:uuid", "m"),
        old("movie:1"), old("series:2"),
    )

    /** What the receiver leaves on record, and so on screen (TvHomeKeeper.republish). */
    private fun republished(
        prefs: Map<String, Any?>,
        from: TvHomeSnapshot? = TvHomeSnapshot()
            .withRow("rensi.home", TvHomeSnapshot.Row("n", "l", emptyList(), oldCards))
            .withWatchNext(listOf(old("wn:a:movie:7"))),
    ) = TvHomeRules.republished(from, prefs)!!

    private fun TvHomeSnapshot.shown() =
        rows["rensi.home"]?.programs.orEmpty().map { "${it["playlist"]}/${it["id"]}" }

    @Test
    fun `an update keeps a row that was fine, channels included`() {
        val open = mapOf("flutter.last_playlist" to "a")
        val all = oldCards.map { "${it["playlist"]}/${it["id"]}" }
        val left = republished(open)
        assertEquals(all, left.shown())
        assertEquals(1, left.watchNext.size)
        // A locked category, or a channel known by its number: only they go.
        val prefix = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu"
        assertEquals(
            all - "a/live:11",
            republished(open + ("flutter.live_locked_channels" to "{\"a\":[\"11\"]}")).shown(),
        )
        assertEquals(
            emptyList<String>(),
            republished(open + ("flutter.locked_categories" to "$prefix![\"1\"]")).shown(),
        )
    }

    @Test
    fun `the old channel cards go only where a lock can't be matched, whenever it is`() {
        val open = mapOf("flutter.last_playlist" to "a")
        // "m" is an M3U playlist with a hidden channel: which card is it?
        val prefs = open + ("flutter.live_hidden_channels" to "{\"m\":[\"tvg|Name\"]}")
        val left = republished(prefs)
        assertEquals(
            listOf("a/wn:a:movie:7", "a/live:10", "a/live:11", "a/movie:1", "a/series:2"),
            left.shown(),
        )
        // The cards of this version say it: nothing to guess.
        val keyed = TvHomeSnapshot().withRow(
            "rensi.home",
            TvHomeSnapshot.Row(
                "n", "l", emptyList(),
                listOf(old("live:uuid", "m") + ("channel" to "tvg|Other"), old("live:u2", "m") + ("channel" to "tvg|Name")),
            ),
        )
        assertEquals(listOf("m/live:uuid"), republished(prefs, from = keyed).shown())
        // The same when the TV starts or six hours later, should the update not
        // have got to it: it is what is left on record that is put back.
        assertEquals(left.shown(), republished(prefs, from = TvHomeSnapshot.parse(left.toJson())).shown())
        // A key with a bar in an Xtream playlist: can't tell either, they all go.
        assertEquals(
            listOf("a/wn:a:movie:7", "m/live:uuid", "a/movie:1", "a/series:2"),
            republished(open + ("flutter.live_locked_channels" to "{\"a\":[\"10|x\"]}")).shown(),
        )
    }

    @Test
    fun `without a record nothing is put back, and all goes if all is forbidden`() {
        val open = mapOf("flutter.last_playlist" to "a")
        // None yet, one that can't be read, or of another version.
        for (json in listOf(null, "{", "{\"version\":2,\"rows\":{},\"watchNext\":[]}")) {
            val recorded = json?.let(TvHomeSnapshot::parse)
            assertNull(recorded)
            assertNull(TvHomeRules.republished(recorded, open))
            for (prefs in listOf(
                open + ("flutter.tv_home_app_locked" to true),
                emptyMap(),
                open + ("flutter.live_locked_channels" to "{"),
            )) {
                // An empty one: written over every row and Watch Next.
                val left = TvHomeRules.republished(recorded, prefs)!!
                assertTrue(left.rows.isEmpty())
                assertTrue(left.watchNext.isEmpty())
            }
        }
    }

    @Test
    fun `channels that are not a list of texts are not understood, so all goes`() {
        assertEquals(mapOf("a" to setOf("1", "t|n")), TvHomeRules.channels("{\"a\":[\"1\"]}", null, "{\"a\":[\"t|n\"]}"))
        for (bad in listOf(
            "{\"a\":\"1\"}", "{\"a\":{\"1\":true}}", "{\"a\":null}", "{\"a\":[1]}",
            "{\"a\":[\"1\",null]}", "{\"a\":[[\"1\"]]}", "[]", "",
        )) {
            assertNull(bad, TvHomeRules.channels(bad))
            assertNull(bad, TvHomeRules.channels("{\"a\":[\"1\"]}", bad))
            assertTrue(
                bad,
                TvHomeRules.forbidden(
                    mapOf("flutter.last_playlist" to "a", "flutter.live_hidden_channels" to bad),
                ).everything,
            )
        }
        assertNull(TvHomeRules.channels(7))
    }

    @Test
    fun `with the app behind its PIN an update or a start leaves nothing`() {
        val open = mapOf("flutter.last_playlist" to "a")
        val scope = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu![\"app\"]"
        for (prefs in listOf(
            open + ("flutter.parental_scope" to scope), // 2.24.2 said no more
            open + ("flutter.tv_home_app_locked" to true),
        )) {
            val left = republished(prefs)
            assertTrue(left.rows.isEmpty())
            assertTrue(left.watchNext.isEmpty())
            // And it is not put back later: what is on record is what is left.
            assertTrue(TvHomeSnapshot.parse(left.toJson())!!.rows.isEmpty())
        }
    }

    @Test
    fun `a row the user took off is written to, not created again`() {
        // Not browsable: the user removed it on the launcher.
        val choice = TvHomeRules.chooseRow(listOf(Row(7, "rensi.home", false)), "rensi.home", types)
        assertEquals(7L, choice.target)
        assertTrue(choice.delete.isEmpty())
        // Nor is a card taken off by hand, unless watched afterwards.
        assertEquals(
            CardAction.STAY_REMOVED,
            TvHomeRules.cardAction(exists = true, browsable = false, storedEngaged = 5, engaged = 5, same = true),
        )
    }

    @Test
    fun `the row of what is being watched is one of ours`() {
        val rows = listOf(Row(1, "rensi.resume", true), Row(2, "rensi.movies", false))
        val movies = TvHomeRules.chooseRow(rows, "rensi.movies", listOf("rensi.home"))
        assertEquals(2L, movies.target)
        assertTrue(movies.delete.isEmpty())
        // On Google TV the single row adopts it: it is the one already shown.
        val home = TvHomeRules.chooseRow(rows, "rensi.home", types + "rensi.resume")
        assertEquals(1L, home.target)
        assertEquals(listOf(2L), home.delete)
    }

    @Test
    fun `deleting history takes what was watched, not the catalogue`() {
        val before = TvHomeSnapshot().withRow(
            "rensi.home",
            row(
                card("wn:a:1"), card("wn:a:e2", about = "series:s"), card("wn:a:3"),
                card("series:s"), card("movie:1"),
            ),
        )
        fun left(w: TvHomeWithdrawal) = ids(before.without(w).rows.getValue("rensi.home").programs)
        assertEquals(listOf("series:s", "movie:1"), left(TvHomeWithdrawal(allResume = true)))
        // One title; an episode by its show, whichever card stands for it.
        assertEquals(
            listOf("wn:a:3", "series:s", "movie:1"),
            left(TvHomeWithdrawal(resumeKeys = setOf("wn:a:1", "series:s"))),
        )
    }
}
