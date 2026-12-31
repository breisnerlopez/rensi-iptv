import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
/// En un arranque en frío (proceso nuevo: lo cerró el sistema, se reinició la
/// TV…) manda SIEMPRE el ajuste «Al abrir Rensi, ir a»; quien quiera volver a
/// donde estaba tiene «Donde lo dejé». Solo si el proceso sigue vivo y Android
/// ha rehecho la pantalla se retoma sin mirar el ajuste: para el usuario, la app
/// no se había cerrado.
abstract final class ResumePoint {
  /// Más allá de esto, abrir la app es empezar de nuevo.
  static const Duration window = Duration(minutes: 30);
  static const Duration _debounce = Duration(seconds: 1);

  /// Este proceso, distinto de cualquier otro: Android reutiliza los números, así
  /// que cuenta también a qué hora nació.
  @visibleForTesting
  static String process = _thisProcess();

  static String _thisProcess() {
    try {
      final stat = File('/proc/self/stat').readAsStringSync();
      // Campo 22; el 2 es el nombre, entre paréntesis, y puede llevar espacios.
      final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
      return '$pid/${fields[19]}';
    } catch (_) {
      return '$pid/${DateTime.now().microsecondsSinceEpoch}';
    }
  }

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
        final alive = last.process == process &&
            !last.closed &&
            DateTime.now().difference(last.at).abs() < window;
        if (alive || start == 'last') {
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

  static ({
    String playlist,
    AppSection section,
    DateTime at,
    bool closed,
    Object? process,
  })? _decode(String? json) {
    if (json == null) return null;
    try {
      final m = jsonDecode(json) as Map;
      return (
        playlist: m['playlist'] as String,
        section: AppSection.values.byName(m['section'] as String),
        at: DateTime.fromMillisecondsSinceEpoch(m['at'] as int),
        closed: m['closed'] == true,
        process: m['process'],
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
        'process': process,
        if (closed) 'closed': true,
      }));
      await UserPreferences.setFocusMemory(jsonEncode(_focus));
    } catch (_) {
      // Solo es comodidad: sin ella se abre en la sección de siempre.
    }
  }
}
