import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_progress.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';

/// Por dónde va cada uno MIENTRAS ve algo: el canal de «Ver a la vez».
///
/// Va aparte de los documentos del grupo a propósito: solo lo leen quienes
/// están viendo algo juntos y solo cuando lo piden, así que no gasta nada a
/// los demás ni entra en la consulta periódica. Otro servicio (uno con
/// tiempo real, por ejemplo) solo tiene que dar estas tres operaciones.
abstract class GroupWatchChannel {
  /// Cada cuánto admite el servicio que el mismo aparato vuelva a escribir.
  Duration get minWatchGap;

  /// Sustituye mi estado.
  Future<void> putWatch(String groupId, Uint8List blob);

  /// El estado de todos los que tienen uno.
  Future<List<GroupDoc>> readWatch(String groupId);

  /// Retira el mío.
  Future<void> clearWatch(String groupId);
}

/// Alguien que está viendo algo ahora.
class GroupWatcher {
  const GroupWatcher({
    required this.memberId,
    required this.name,
    required this.key,
    required this.isPlaying,
    required this.isMe,
    required Duration position,
    required DateTime at,
    this.rate = 1,
  })  : _position = position,
        _at = at;

  /// La persona (el de [GroupMember.id]).
  final String memberId;
  final String name;

  /// Qué ve: la identidad común del contenido (`GroupContent`).
  final String key;
  final bool isPlaying;

  /// Soy yo, en otro aparato mío.
  final bool isMe;
  final Duration _position;
  final DateTime _at;

  /// A qué velocidad reproduce (1 = normal).
  final double rate;

  /// Por dónde va en [now] (hora de este aparato): si está reproduciendo, lo
  /// que dijo más lo que ha pasado desde entonces. No hace falta volver a
  /// preguntar para seguirle el paso.
  Duration positionAt(DateTime now) {
    if (!isPlaying) return _position;
    final passed = now.difference(_at);
    return passed.isNegative ? _position : _position + passed * rate;
  }
}

/// «Ver a la vez»: digo por dónde voy mientras veo algo y, cuando lo pido,
/// me entero de por dónde van los demás («Ponerme donde va Ana»).
///
/// - No toca el reproductor: quien lo integra llama a [report] con lo que el
///   reproductor ya sabe (posición, si está en pausa) y a [stop] al salir.
/// - Escribe poco: solo cuando algo cambia de verdad (empezar, pausar,
///   reanudar, saltar); mientras se reproduce sin más, los demás calculan.
/// - Lee solo a petición ([watchers]): una consulta cada vez.
/// - La cita y la cuenta atrás no pasan por aquí: van con la lista del grupo
///   ([GroupService.dates]) y no cuestan lecturas.
class GroupWatch {
  GroupWatch(
    this.service, {
    DateTime Function()? clock,
    Future<void> Function(Duration)? wait,
  })  : _clock = clock ?? DateTime.now,
        _wait = wait ?? Future<void>.delayed;

  final GroupService service;
  final DateTime Function() _clock;
  final Future<void> Function(Duration) _wait;

  /// Lo más que este aparato escribe en una hora, pase lo que pase en el
  /// reproductor (alguien saltando sin parar, un fallo de quien lo integra):
  /// pasado el tope se calla hasta que la hora avance.
  static const maxWritesPerHour = 40;
  final _writes = <int>[];

  bool _mayWrite(int here) {
    _writes.removeWhere((t) => t > here || here - t >= 3600 * 1000);
    return _writes.length < maxWritesPerHour;
  }

  static const format = 1;

  /// Lo que puede desviarse la posición de lo esperado sin que sea un salto.
  static const jump = Duration(seconds: 5);

  /// Un estado «reproduciendo» más viejo que esto es de alguien que se fue
  /// sin avisar.
  static const stale = Duration(hours: 6);

  static const _purpose = 'watch';

  GroupWatchChannel? get _channel {
    final b = service.backend;
    return b is GroupWatchChannel ? b as GroupWatchChannel : null;
  }

  /// El servicio tiene canal y hay grupo.
  bool get isAvailable => _channel != null && service.hasGroup;

  // Lo último que dije, para no repetirlo.
  String? _key;
  bool _playing = false;
  int _position = 0, _shared = 0, _sentAt = 0;
  double _rate = 1;
  bool _published = false;

  /// Hay un cambio que aún no se ha podido decir (demasiado seguido).
  bool get hasPending => _pending;
  bool _pending = false;

  /// Lo que los demás calculan que llevo ahora con lo último que dije.
  int _expected(int shared) => _playing
      ? _position + ((shared - _shared) * _rate).round()
      : _position;

  /// Digo por dónde voy. Se puede llamar a menudo (cada segundo, con cada
  /// avance del reproductor): solo sale una escritura cuando cambia lo que
  /// veo, si reproduzco o paro, o si salto. Devuelve si se escribió.
  ///
  /// Con «compartir lo que veo» apagado, o con el título marcado «no
  /// compartir», no se dice nada.
  Future<bool> report({
    required String key,
    required Duration position,
    required bool playing,
    double rate = 1,
  }) async {
    final channel = _channel;
    final m = service.membership;
    if (channel == null || m == null) return false;
    if (!m.share || service.isHidden(key) || !GroupContent.isValid(key)) {
      if (_published) await stop();
      return false;
    }
    final shared = service.sharedNow;
    final ms = position.inMilliseconds < 0 ? 0 : position.inMilliseconds;
    final speed = rate.isFinite && rate > 0 ? rate.clamp(0.25, 4.0) : 1.0;
    final changed = !_published ||
        key != _key ||
        playing != _playing ||
        (playing && (speed - _rate).abs() > 0.01) ||
        (ms - _expected(shared)).abs() > jump.inMilliseconds;
    if (!changed) {
      _pending = false;
      return false;
    }
    final here = _clock().millisecondsSinceEpoch;
    final soon = _published &&
        here >= _sentAt &&
        here - _sentAt < channel.minWatchGap.inMilliseconds;
    if (soon || !_mayWrite(here)) {
      // Enseguida se volverá a llamar con la posición al día.
      _pending = true;
      return false;
    }
    final blob = await service.sealAs(_purpose, {
      'v': format,
      'k': key,
      'p': ms,
      't': shared,
      's': playing ? 1 : 0,
      if (speed != 1.0) 'r': (speed * 1000).round(),
    });
    _writes.add(here);
    await service.request((_) => channel.putWatch(m.groupId, blob));
    _key = key;
    _playing = playing;
    _rate = speed;
    _position = ms;
    _shared = shared;
    _sentAt = here;
    _published = true;
    _pending = false;
    return true;
  }

  /// Dejo de ver: retiro mi estado. Si no llegué a decir nada, no gasta.
  Future<void> stop() async {
    final channel = _channel;
    final m = service.membership;
    final was = _published;
    _published = false;
    _pending = false;
    _key = null;
    if (!was || channel == null || m == null) return;
    // El servicio no deja retirar lo recién escrito (si dejara, borrar y
    // volver a crear sería escribir sin espera): se aguarda lo que falte.
    final here = _clock().millisecondsSinceEpoch;
    final left = channel.minWatchGap.inMilliseconds - (here - _sentAt);
    if (left > 0 && left <= channel.minWatchGap.inMilliseconds) {
      await _wait(Duration(milliseconds: left));
    }
    try {
      await service.request((_) => channel.clearWatch(m.groupId));
    } on GroupException {
      // Caduca solo: un estado viejo se ignora.
    }
  }

  /// Lo más que dura algo que se ve.
  static const _maxPosition = Duration(days: 2);

  /// El único sitio donde se decide si el estado que publicó OTRO se acepta:
  /// cada campo con su tipo y su rango. [shared] es la hora del servicio.
  /// Null si algo no cuadra.
  static ({String key, int position, int at, bool playing, double rate})?
      _parse(Object? j, int shared) {
    if (j is! Map || j['v'] != format) return null;
    final k = j['k'], p = j['p'], t = j['t'], s = j['s'], r = j['r'];
    if (k is! String || k.length > 200 || !GroupContent.isValid(k)) {
      return null;
    }
    if (p is! int || p < 0 || p > _maxPosition.inMilliseconds) return null;
    if (s != 0 && s != 1) return null;
    // Ni del futuro ni de hace tanto que ya no puede ser verdad: en pausa
    // se guarda más, pero no para siempre.
    // (Comparando, no restando: con una hora imposible la resta desborda.)
    if (t is! int || t > shared + 60000) return null;
    if (t < shared - (s == 1 ? stale : _maxPosition).inMilliseconds) {
      return null;
    }
    if (r != null && (r is! int || r < 250 || r > 4000)) return null;
    return (
      key: k,
      position: p,
      at: t,
      playing: s == 1,
      rate: r is int ? r / 1000 : 1.0,
    );
  }

  /// Para las pruebas de valores extremos.
  @visibleForTesting
  static bool debugAccepts(Object? state, int shared) =>
      _parse(state, shared) != null;

  /// Quién está viendo algo ahora (con [key], solo ese título). Una consulta
  /// al servicio cada vez que se llama: es lo que hay detrás de «Ponerme
  /// donde va Ana». Lo que no se entiende se ignora.
  Future<List<GroupWatcher>> watchers({String? key}) async {
    final channel = _channel;
    final m = service.membership;
    if (channel == null || m == null) return const [];
    final docs = await service.request((_) => channel.readWatch(m.groupId));
    final shared = service.sharedNow;
    final latest = <String, ({GroupWatcher watcher, int at})>{};
    for (final d in docs) {
      if (d.memberId == m.memberId) continue;
      final who = service.memberOfDevice(d.memberId);
      if (who == null) continue;
      try {
        final seen = _parse(
            await service.openAs(d.memberId, _purpose, d.blob), shared);
        if (seen == null || (key != null && seen.key != key)) continue;
        final watcher = GroupWatcher(
          memberId: who.id,
          name: who.name,
          key: seen.key,
          isPlaying: seen.playing,
          isMe: who.isMe,
          position: Duration(milliseconds: seen.position),
          at: service.localOf(seen.at),
          rate: seen.rate,
        );
        // Una persona con dos aparatos encendidos: vale el último.
        final old = latest[who.id];
        if (old == null || seen.at > old.at) {
          latest[who.id] = (watcher: watcher, at: seen.at);
        }
      } catch (_) {
        // Un estado hecho para romper no estropea los de los demás.
      }
    }
    return [for (final e in latest.values) e.watcher]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }
}
