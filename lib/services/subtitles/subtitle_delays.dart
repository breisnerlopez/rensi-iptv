import 'dart:convert';

import 'package:rensi_iptv/repositories/prefs/cine_prefs.dart';

/// El retraso de los subtítulos es de cada archivo, no del aparato: se recuerda
/// por título y el siguiente empieza en 0.
abstract final class SubtitleDelays {
  static const maxTitles = 200;

  static Future<Map<String, dynamic>> _all() async =>
      (jsonDecode(await subtitleDelaysPref.read()) as Map)
          .cast<String, dynamic>();

  static Future<int> of(String title) async => switch ((await _all())[title]) {
        final int ms => ms,
        _ => 0,
      };

  static Future<void> save(String title, int ms) async {
    final all = await _all()
      ..remove(title);
    if (ms != 0) all[title] = ms; // al final: los más antiguos caen primero
    while (all.length > maxTitles) {
      all.remove(all.keys.first);
    }
    await subtitleDelaysPref.write(jsonEncode(all));
  }
}
