import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';

/// Por dónde empieza la app esta vez.
@immutable
class StartPlan {
  const StartPlan(this.section,
      {this.restoreFocus = false, this.playLastChannel = false});

  final AppSection section;

  /// Se vuelve a donde se estaba: también al mismo elemento.
  final bool restoreFocus;
  final bool playLastChannel;
}

/// Recuerda en el dispositivo la sección y el elemento en los que se estaba.
///
/// Android mata la app en segundo plano cuando otra pide memoria (en una TV,
/// casi siempre): al volver debe parecer que no pasó nada. Si en cambio se
/// salió a propósito, manda el ajuste «Al abrir Rensi».
abstract final class ResumePoint {
  /// Más allá de esto, abrir la app es empezar de nuevo.
  static const Duration window = Duration(minutes: 30);
  static const Duration _debounce = Duration(seconds: 1);

  static bool _launched = false;
  static bool _restoring = false;

  /// Se ha salido a propósito. Android manda después `paused`, que no puede
  /// deshacerlo.
  static bool _closed = false;
  static Map<String, String> _focus = {};
  static ({String playlist, AppSection section})? _here;
  static Timer? _timer;

  @visibleForTesting
  static void reset() {
    _launched = _restoring = _closed = false;
    _focus = {};
    _here = null;
    _timer?.cancel();
    _timer = null;
  }

  /// Lo decide el primer armazón que se monta; los siguientes (cambiar de
  /// lista) reciben null y abren donde se les diga.
  static Future<StartPlan?> launch(String playlistId) async {
    if (_launched) return null;
    _launched = true;
    try {
      final start = await UserPreferences.getStartSection();
      final last = _decode(await UserPreferences.getLastSection());
      if (last != null && last.playlist == playlistId) {
        final killed = !last.closed &&
            DateTime.now().difference(last.at).abs() < window;
        if (killed || start == 'last') {
          final saved = await UserPreferences.getFocusMemory();
          _focus = {
            for (final e in (jsonDecode(saved ?? '{}') as Map).entries)
              '${e.key}': '${e.value}',
          };
          _restoring = true;
          return StartPlan(last.section, restoreFocus: true);
        }
      }
      return switch (start) {
        'channel' =>
          const StartPlan(AppSection.live, playLastChannel: true),
        _ => StartPlan(
            AppSection.values.asNameMap()[start] ?? AppSection.home),
      };
    } catch (_) {
      return const StartPlan(AppSection.home);
    }
  }

  static ({String playlist, AppSection section, DateTime at, bool closed})?
      _decode(String? json) {
    if (json == null) return null;
    try {
      final m = jsonDecode(json) as Map;
      return (
        playlist: m['playlist'] as String,
        section: AppSection.values.byName(m['section'] as String),
        at: DateTime.fromMillisecondsSinceEpoch(m['at'] as int),
        closed: m['closed'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  /// El elemento en el que se estaba en [section], una sola vez y solo si se
  /// está recuperando la sesión anterior.
  static String? takeFocus(String playlistId, AppSection section) =>
      _restoring ? _focus.remove('$playlistId|${section.name}') : null;

  static void rememberFocus(
      String playlistId, AppSection section, String value) {
    final key = '$playlistId|${section.name}';
    _focus.remove(key);
    _focus[key] = value;
    while (_focus.length > 12) {
      _focus.remove(_focus.keys.first);
    }
    _later();
  }

  static void rememberSection(String playlistId, AppSection section) {
    _here = (playlist: playlistId, section: section);
    _later();
  }

  /// Se desmonta el armazón: guarda ya lo que estuviera esperando.
  static void flush() {
    if (_timer != null) unawaited(save());
    _here = null;
  }

  /// La app vuelve a estar delante: cuenta como abierta otra vez.
  static void reopened() {
    if (!_closed) return;
    _closed = false;
    _later();
  }

  static void _later() {
    if (_here == null) return; // sin armazón no hay a dónde volver
    _timer ??= Timer(_debounce, () => unawaited(save()));
  }

  /// [closed]: el usuario ha salido de la app con ATRÁS.
  static Future<void> save({bool closed = false}) async {
    _timer?.cancel();
    _timer = null;
    final here = _here;
    if (here == null || (_closed && !closed)) return;
    _closed = closed;
    try {
      await UserPreferences.setLastSection(jsonEncode({
        'playlist': here.playlist,
        'section': here.section.name,
        'at': DateTime.now().millisecondsSinceEpoch,
        if (closed) 'closed': true,
      }));
      await UserPreferences.setFocusMemory(jsonEncode(_focus));
    } catch (_) {
      // Solo es comodidad: sin ella se abre en la sección de siempre.
    }
  }
}
