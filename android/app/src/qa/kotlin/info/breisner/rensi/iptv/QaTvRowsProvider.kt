package info.breisner.rensi.iptv

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.net.Uri
import android.os.Binder
import android.os.Bundle

/**
 * Lo que la app QA tiene publicado en el proveedor de TV, para leerlo y vaciarlo
 * por adb en los dispositivos sin `adb root` (scripts/qa-f6.5.sh): la shell no
 * tiene permiso para leer el proveedor, y esto contesta aunque Flutter no corra.
 *
 *     content query --uri content://<paquete>.qarows/preview_program
 *     content delete --uri content://<paquete>.qarows/watch_next_program
 *     content call --uri content://<paquete>.qarows --method lock --arg '["100"]'
 *
 * `lock` guarda las categorías bloqueadas; con la app parada, vale al abrirla.
 * Solo en la variante QA y solo para quien tenga DUMP (la shell).
 */
class QaTvRowsProvider : ContentProvider() {
    private fun target(uri: Uri): Uri? = uri.pathSegments.singleOrNull()
        ?.takeIf { it in setOf("preview_program", "watch_next_program", "channel") }
        ?.let { Uri.parse("content://android.media.tv/$it") }

    /** El proveedor de TV ya limita a cada app a lo suyo. */
    private fun <T> asApp(work: () -> T): T {
        val shell = Binder.clearCallingIdentity()
        try {
            return work()
        } finally {
            Binder.restoreCallingIdentity(shell)
        }
    }

    override fun onCreate(): Boolean = true

    override fun query(
        uri: Uri, projection: Array<String>?, selection: String?,
        selectionArgs: Array<String>?, sortOrder: String?,
    ): Cursor? = target(uri)?.let {
        asApp { context!!.contentResolver.query(it, projection, null, null, null) }
    }

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<String>?): Int =
        target(uri)?.let { asApp { context!!.contentResolver.delete(it, null, null) } } ?: 0

    override fun call(method: String, arg: String?, extras: Bundle?): Bundle? {
        // `call` no comprueba los permisos del manifiesto.
        context!!.enforceCallingPermission(android.Manifest.permission.DUMP, null)
        if (method != "lock") return null
        val edit = context!!
            .getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).edit()
        if (arg.isNullOrEmpty()) {
            edit.remove(LOCKED)
        } else {
            edit.putString(LOCKED, LIST_PREFIX + arg)
        }
        return Bundle().apply { putBoolean("saved", edit.commit()) }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun update(
        uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<String>?,
    ): Int = 0

    override fun getType(uri: Uri): String? = null

    private companion object {
        const val LOCKED = "flutter.locked_categories"

        /** Con el que shared_preferences marca una lista de textos. */
        const val LIST_PREFIX = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu!"
    }
}
