// El paso por el que sale cualquier consulta al proveedor que provoque alguien
// de fuera (los episodios de una serie que la TV aún no abrió). Las cuentas de
// IPTV tienen pocas conexiones y los proveedores cortan a quien pregunta de
// más: desde fuera no se puede hacer preguntar a la TV sin medida.
//
// Es de la base para que lo compartan todas las áreas: `item.open` del relevo
// y la búsqueda de la cara app usan el MISMO paso ([ProviderGate.series]), así
// que los topes son de la TV entera, no de cada área.
import 'dart:async';

import 'app_commands.dart';

/// Quién pide, para repartir topes: el aparato si se sabe; si no, su papel.
String sessionOf(CommandContext c) => '${c.role.name}:${c.deviceId}';

enum GateAnswer {
  /// El proveedor contestó (ahora o hace poco) y lo que trajo está guardado.
  yes,

  /// Contestó que no hay, o falló (también se recuerda).
  no,

  /// Pasado el tope: no se consultó.
  limited,
}

/// - Una consulta en vuelo por clave: quien llega mientras, espera esa.
/// - Lo contestado (también «no hay» y el fallo) vale [cacheFor]: no se repite.
/// - Como mucho [perMinute] consultas por minuto entre todos, y
///   [perSessionPerMinute] por quien pregunta.
class ProviderGate {
  ProviderGate(
    this._fetch, {
    this.cacheFor = const Duration(minutes: 10),
    this.perMinute = 6,
    this.perSessionPerMinute = 2,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// El de los episodios de una serie, compartido por toda la app. Lo pone
  /// quien sabe preguntar al proveedor (handoff_host.dart); las pruebas ponen
  /// el suyo.
  static ProviderGate? series;

  final Future<bool> Function(String key) _fetch;
  final Duration cacheFor;
  final int perMinute, perSessionPerMinute;
  final DateTime Function() _now;

  final _flying = <String, Future<bool>>{};
  final _known = <String, (bool, DateTime)>{};
  final _spent = <(String, DateTime)>[];

  /// Cuántas consultas han salido de verdad (pruebas, diagnóstico).
  int fetched = 0;

  /// Consulta [key] si toca. true = [GateAnswer.yes].
  Future<bool> ask(String key, {String session = ''}) async =>
      await tryAsk(key, session: session) == GateAnswer.yes;

  /// Lo mismo, distinguiendo «no hay» de «pasado el tope».
  Future<GateAnswer> tryAsk(String key, {String session = ''}) async {
    GateAnswer of(bool ok) => ok ? GateAnswer.yes : GateAnswer.no;
    final now = _now();
    final known = _known[key];
    if (known != null && now.difference(known.$2) < cacheFor) {
      return of(known.$1);
    }
    final flying = _flying[key];
    if (flying != null) return of(await flying);
    _spent
        .removeWhere((s) => now.difference(s.$2) >= const Duration(minutes: 1));
    if (_spent.length >= perMinute ||
        _spent.where((s) => s.$1 == session).length >= perSessionPerMinute) {
      return GateAnswer.limited;
    }
    _spent.add((session, now));
    fetched++;
    // Sin dejar crecer la memoria con ids inventados.
    if (_known.length > 500) _known.remove(_known.keys.first);
    return of(await (_flying[key] = () async {
      var ok = false;
      try {
        ok = await _fetch(key);
      } catch (_) {
        ok = false;
      } finally {
        _known[key] = (ok, _now());
        unawaited(_flying.remove(key));
      }
      return ok;
    }()));
  }
}
