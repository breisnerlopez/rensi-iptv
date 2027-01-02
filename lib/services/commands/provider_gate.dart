// El paso por el que sale cualquier consulta al proveedor que provoque alguien
// de fuera (los episodios de una serie que la TV aún no abrió). Las cuentas de
// IPTV tienen pocas conexiones y los proveedores cortan a quien pregunta de
// más: desde fuera no se puede hacer preguntar a la TV sin medida.
//
// Es de la base para que lo compartan todas las áreas: `item.open` del relevo,
// la búsqueda de la cara app y la puerta de los envíos del teléfono
// (`CastReceiverRuntime`) usan el MISMO paso ([ProviderGate.series]), así que
// los topes son de la TV entera, no de cada área. Quien pregunta por una lista
// que no es la activa trae su propia forma de pedir ([tryAsk] con `fetch`).
import 'dart:async';

import 'app_commands.dart';

/// Quién pide, para repartir topes: el aparato si se sabe; si no, su papel.
String sessionOf(CommandContext c) => '${c.role.name}:${c.deviceId}';

enum GateAnswer {
  /// El proveedor contestó (ahora o hace poco) y lo que trajo está guardado.
  yes,

  /// Contestó que no hay (se recuerda [ProviderGate.cacheFor]), o falló (se
  /// recuerda poco: [ProviderGate.failFor]; un fallo suele ser pasajero).
  no,

  /// Pasado el tope: no se consultó.
  limited,
}

/// - Una consulta en vuelo por clave: quien llega mientras, espera esa.
/// - Lo contestado (también «no hay») vale [cacheFor]: no se repite. Un fallo
///   (la consulta lanzó: sin red, tiempo agotado) solo [failFor].
/// - Como mucho [perMinute] consultas por minuto entre todos, y
///   [perSessionPerMinute] por quien pregunta.
class ProviderGate {
  ProviderGate(
    this._fetch, {
    this.cacheFor = const Duration(minutes: 10),
    this.failFor = const Duration(seconds: 45),
    this.perMinute = 6,
    this.perSessionPerMinute = 2,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// El de los episodios de una serie, compartido por toda la app. Lo pone
  /// quien sabe preguntar al proveedor (handoff_host.dart); las pruebas ponen
  /// el suyo.
  static ProviderGate? series;

  final Future<bool> Function(String key) _fetch;
  final Duration cacheFor, failFor;
  final int perMinute, perSessionPerMinute;
  final DateTime Function() _now;

  final _flying = <String, Future<bool>>{};
  /// clave → (respuesta, cuándo, hasta cuándo vale).
  final _known = <String, (bool, DateTime, Duration)>{};
  final _spent = <(String, DateTime)>[];

  /// Cuántas consultas han salido de verdad (pruebas, diagnóstico).
  int fetched = 0;

  /// Consulta [key] si toca. true = [GateAnswer.yes].
  Future<bool> ask(String key,
          {String session = '', Future<bool> Function()? fetch}) async =>
      await tryAsk(key, session: session, fetch: fetch) == GateAnswer.yes;

  /// Lo mismo, distinguiendo «no hay» de «pasado el tope».
  /// [fetch]: cómo pedirlo esta vez, en lugar de lo de siempre (otra lista).
  /// Si lanza, es un fallo; si contesta false, es que no hay.
  Future<GateAnswer> tryAsk(String key,
      {String session = '', Future<bool> Function()? fetch}) async {
    GateAnswer of(bool ok) => ok ? GateAnswer.yes : GateAnswer.no;
    final now = _now();
    final known = _known[key];
    if (known != null && now.difference(known.$2) < known.$3) {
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
    final flight = () async {
      var ok = false, failed = false;
      try {
        ok = await (fetch != null ? fetch() : _fetch(key));
      } catch (_) {
        failed = true;
      } finally {
        _known[key] = (ok, _now(), failed ? failFor : cacheFor);
      }
      return ok;
    }();
    // Se quita al acabar, nunca antes de apuntarla: una consulta que lanza
    // sin esperar a nada acabaría antes de estar apuntada y se quedaría.
    _flying[key] = flight;
    unawaited(flight.whenComplete(() => _flying.remove(key)));
    return of(await flight);
  }
}
