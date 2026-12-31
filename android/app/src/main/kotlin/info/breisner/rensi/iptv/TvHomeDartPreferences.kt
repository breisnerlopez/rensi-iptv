package info.breisner.rensi.iptv

import android.content.Context

/** What the app saved from Dart (UserPreferences), to be read without Flutter. Never written here. */
internal fun dartPreferences(context: Context): Map<String, Any?> =
    context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).all
