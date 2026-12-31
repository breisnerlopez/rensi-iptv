package info.breisner.rensi.iptv

import android.app.SearchManager
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.DatabaseErrorHandler
import android.database.MatrixCursor
import android.database.sqlite.SQLiteDatabase
import android.net.Uri
import android.provider.BaseColumns
import android.util.Log
import java.io.File
import java.text.Normalizer
import java.util.Locale
import org.json.JSONArray

/**
 * Títulos propios para la búsqueda global de Google TV. Solo lectura, y solo
 * para quien tenga el permiso GLOBAL_SEARCH (el buscador del sistema).
 *
 * Corre en su propio proceso (ver el manifiesto) A PROPÓSITO: la app abre la
 * base con su propio SQLite, y dos copias de SQLite en un mismo proceso se
 * pisan los bloqueos del archivo y pueden dañarlo.
 *
 * Nunca devuelve direcciones ni credenciales: solo título, año e
 * identificadores. Lo oculto y lo protegido con PIN no sale nunca, y si no se
 * puede leer qué está oculto, no se responde nada.
 */
class SearchSuggestionsProvider : ContentProvider() {

    override fun onCreate(): Boolean = true

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor {
        val out = MatrixCursor(COLUMNS)
        val raw = selectionArgs?.firstOrNull()?.takeIf { it.isNotBlank() }
            ?: uri.lastPathSegment?.takeIf { it != SearchManager.SUGGEST_URI_PATH_QUERY }
            ?: return out
        val text = fold(raw)
        if (text.length < 2) return out
        try {
            search(text, out)
        } catch (e: Exception) {
            // Sin índice todavía, base ocupada o preferencias ilegibles.
            Log.w("RensiSearch", "sin sugerencias: ${e.javaClass.simpleName}")
        }
        return out
    }

    private fun search(text: String, out: MatrixCursor) {
        val context = context ?: return
        val file = File(context.filesDir, DATABASE)
        if (!file.exists()) return
        val excluded = excludedCategories(context)
        // El manejador por defecto BORRA una base que crea dañada: aquí, jamás.
        val keep = DatabaseErrorHandler { }
        SQLiteDatabase.openDatabase(
            file.path, null, SQLiteDatabase.OPEN_READONLY, keep,
        ).use { db ->
            val sql = SQL.replace("/*excluidas*/", excluded.joinToString(",") { "?" })
            val args = arrayOf(" $text", *excluded.toTypedArray())
            db.rawQuery(sql, args).use { c ->
                while (c.moveToNext()) {
                    val kind = TYPES.getOrNull(c.getInt(0)) ?: continue
                    val link = Uri.Builder().scheme("rensi").authority("search")
                        .appendQueryParameter("p", c.getString(1))
                        .appendQueryParameter("t", kind)
                        .appendQueryParameter("id", c.getString(2))
                        .build().toString()
                    out.newRow()
                        .add(BaseColumns._ID, out.count)
                        .add(SearchManager.SUGGEST_COLUMN_TEXT_1, c.getString(3))
                        .add(
                            SearchManager.SUGGEST_COLUMN_PRODUCTION_YEAR,
                            if (c.isNull(4)) null else c.getInt(4),
                        )
                        .add(SearchManager.SUGGEST_COLUMN_CONTENT_TYPE, "video/mp4")
                        .add(SearchManager.SUGGEST_COLUMN_IS_LIVE, if (kind == "live") 1 else 0)
                        .add(SearchManager.SUGGEST_COLUMN_INTENT_DATA, link)
                }
            }
        }
    }

    /**
     * Categorías ocultas y protegidas, de las preferencias de Flutter. Lanza si
     * el formato no es el esperado: mejor no responder que enseñar de más.
     */
    @Suppress("DEPRECATION") // Vuelve a leer lo que haya escrito el otro proceso.
    private fun excludedCategories(context: Context): List<String> {
        val prefs = context.getSharedPreferences(
            "FlutterSharedPreferences", Context.MODE_MULTI_PROCESS,
        )
        return listOf("flutter.hidden_categories", "flutter.locked_categories").flatMap { key ->
            val value = prefs.getString(key, null) ?: return@flatMap emptyList<String>()
            require(value.startsWith(JSON_LIST_PREFIX)) { key }
            val list = JSONArray(value.substring(JSON_LIST_PREFIX.length))
            List(list.length()) { list.getString(it) }
        }.distinct()
    }

    /** Igual que `foldSearchText` en Dart para lo que se dicta: ver el test. */
    private fun fold(raw: String): String =
        Normalizer.normalize(raw.lowercase(Locale.ROOT), Normalizer.Form.NFD)
            .replace(Regex("\\p{Mn}+"), "")
            .replace(Regex("['’`´]"), "")
            .replace(Regex("[^\\p{L}\\p{N}]+"), " ")
            .trim()
            .split(' ')
            .filterIndexed { i, word -> i == 0 || word !in CONNECTORS }
            .joinToString(" ")

    override fun getType(uri: Uri): String = SearchManager.SUGGEST_MIME_TYPE
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, args: Array<out String>?): Int = 0
    override fun update(
        uri: Uri, values: ContentValues?, selection: String?, args: Array<out String>?,
    ): Int = 0

    private companion object {
        const val DATABASE = "rensi-iptv.sqlite"

        /** shared_preferences_android ≥ 2.4: prefijo de lista + «!» + JSON. */
        const val JSON_LIST_PREFIX = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu!"

        val CONNECTORS = setOf("y", "and", "e", "et", "und")

        /** En el orden de `ContentType`. */
        val TYPES = listOf("live", "movie", "series")

        val COLUMNS = arrayOf(
            BaseColumns._ID,
            SearchManager.SUGGEST_COLUMN_TEXT_1,
            SearchManager.SUGGEST_COLUMN_PRODUCTION_YEAR,
            SearchManager.SUGGEST_COLUMN_CONTENT_TYPE,
            SearchManager.SUGGEST_COLUMN_IS_LIVE,
            SearchManager.SUGGEST_COLUMN_INTENT_DATA,
        )

        // La tabla la crea SearchRepository (Dart). La categoría se mira en la
        // fila actual del catálogo, no en el índice, que puede ir por detrás.
        // test/services/assistant_search_test.dart ejecuta esta misma consulta.
        const val SQL = """
            SELECT i.id / 4294967296 AS kind, i.pl, i.item,
                COALESCE(m.clean_title, m.name, s.clean_title, s.name,
                    l.name, u.clean_title, u.name) AS title,
                COALESCE(m.release_year, s.release_year, u.release_year) AS year
            FROM (
                SELECT id, src, pl, item, t FROM search_index_v2
                WHERE src >= 0 AND instr(t, ?) > 0
                ORDER BY length(t) LIMIT 200
            ) i
            LEFT JOIN vod_streams m
                ON i.src = 1 AND m.playlist_id = i.pl AND m.stream_id = i.item
            LEFT JOIN series_streams s
                ON i.src = 2 AND s.playlist_id = i.pl AND s.series_id = i.item
            LEFT JOIN live_streams l
                ON i.src = 0 AND l.playlist_id = i.pl AND l.stream_id = i.item
            LEFT JOIN m3u_items u
                ON i.src = 3 AND u.playlist_id = i.pl AND u.id = i.item
            WHERE title IS NOT NULL
                AND COALESCE(m.category_id, s.category_id, l.category_id,
                    u.category_id, '') NOT IN (/*excluidas*/)
            ORDER BY length(i.t), i.id LIMIT 20
        """
    }
}
