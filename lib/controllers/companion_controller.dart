// «Manejar la TV» desde el móvil: encuentra la TV, se conecta (con el pase
// guardado o con el código de su pantalla), mantiene la conexión viva y le
// pide órdenes. Las pantallas (lib/screens/companion/) solo pintan lo que hay
// aquí.
//
// Promesas que cumple:
// - Ningún botón muerto: toda orden acaba en una respuesta o en un código de
//   error, en [fastReply] como mucho.
// - Si la TV deja de contestar (dormida, otra dirección, el móvil estuvo
//   bloqueado) se reconecta solo; si no puede, lo dice ([CompanionProblem]).
// - La segunda vez no pregunta nada: recuerda la última TV y su pase.
//
// Dart puro salvo ChangeNotifier.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../services/cast/cast_handoff.dart';
import '../services/cast/cast_sender_channel.dart' show CastDevice, castDeviceAtAddress;
import '../services/commands/app_commands.dart' show CommandError;
import '../services/commands/areas/companion_commands.dart';
import '../services/local_hub/hub_client.dart';
import 'companion_models.dart';

enum CompanionPhase {
  /// Buscando TV en la red.
  searching,

  /// Hay varias (o una sin emparejar): se elige.
  choosing,
  connecting,

  /// La TV enseña un código: hay que escribirlo.
  pin,

  /// Conectado: se puede pedir.
  ready,

  /// Se perdió la conexión y se está recuperando.
  reconnecting,

  /// No se puede seguir: ver [CompanionController.problem].
  problem,
}

enum CompanionProblem {
  /// No aparece ninguna TV con Rensi.
  noTv,

  /// El móvil no está en una wifi (datos móviles o sin red).
  noWifi,

  /// La TV conocida no contesta: dormida, apagada o en otra wifi.
  unreachable,

  /// La TV tiene una versión de Rensi que no sabe de esto.
  outdated,

  /// La TV tiene la función apagada en Ajustes.
  off,

  /// El dueño no dejó a este móvil manejar la TV (solo enviar o traer).
  denied,
}

/// Códigos que solo pone el móvil (los demás vienen de la TV).
abstract final class CompanionLocal {
  static const unreachable = HandoffCode.unreachable;
  static const timeout = HandoffCode.timeout;

  /// Esa lista no permite pasar lo que se ve a otra TV.
  static const cannotMove = 'cannot_move';

  /// La TV pasó a otra lo que se veía (`handoff.send`).
  static const moved = 'moved';

  /// No hay otra TV a la que pasar.
  static const noOtherTv = 'no_other_tv';

  /// La TV elegida es la misma.
  static const sameTv = 'same_tv';
}

/// La última TV usada, para volver a ella sin buscar.
abstract class CompanionMemory {
  Future<CastDevice?> last();
  Future<void> remember(CastDevice device);
  Future<void> forget();
}

class CompanionController extends ChangeNotifier {
  CompanionController({
    required this.discover,
    required this.newClient,
    required this.memory,
    this.isOnWifi,
    this.pollEvery = const Duration(milliseconds: 1500),
    this.fastReply = const Duration(seconds: 2),
    this.slowReply = const Duration(seconds: 8),
    this.typingGap = const Duration(milliseconds: 250),
  });

  final Future<List<CastDevice>> Function() discover;
  final HubClient Function() newClient;
  final CompanionMemory memory;

  /// null = no se sabe (no se distingue «sin wifi» de «sin TV»).
  final Future<bool> Function()? isOnWifi;

  /// Cada cuánto se pregunta a la TV qué se ve y qué campo tiene.
  final Duration pollEvery;

  /// Tope de una orden de mando. Pasado, «La TV no responde».
  final Duration fastReply;

  /// Tope de una búsqueda o una lista.
  final Duration slowReply;

  /// Separación mínima entre dos envíos del texto que se escribe: el freno de
  /// la TV admite 300 órdenes por minuto.
  final Duration typingGap;

  // ── Estado ────────────────────────────────────────────────────────────────

  CompanionPhase _phase = CompanionPhase.searching;
  CompanionPhase get phase => _phase;

  CompanionProblem? _problem;
  CompanionProblem? get problem => _problem;

  List<CastDevice> _tvs = const [];

  /// Las TV encontradas en la red.
  List<CastDevice> get tvs => _tvs;

  Set<String> _trusted = const {};
  bool isTrusted(CastDevice d) =>
      d.tvId.isNotEmpty && _trusted.contains(d.tvId);

  CastDevice? _device;

  /// La TV elegida.
  CastDevice? get device => _device;
  String get tvName => (_target ?? _device)?.name ?? '';

  /// La TV a la que se está pasando lo que se ve, mientras se conecta.
  CastDevice? _target;

  bool _wrongPin = false;
  bool get wrongPin => _wrongPin;

  bool _forgotten = false;

  /// La TV ya no reconoce este móvil (se olvidó allí o se restauró una
  /// copia): pide el código otra vez.
  bool get forgotten => _forgotten;

  TvTextField? _text;

  /// El campo con el foco en la TV, o null si no hay.
  TvTextField? get text => _text;

  bool _textKnown = false;

  /// Ya se le preguntó a la TV por su campo al menos una vez.
  bool get textKnown => _textKnown;

  int _textRevision = 0;

  /// Sube cuando el texto cambió EN LA TV (no por lo que escribe este móvil).
  int get textRevision => _textRevision;

  TvPlayer? _player;

  /// Lo que se ve en la TV, o null si nada.
  TvPlayer? get player => _player;

  bool _playerKnown = false;
  bool get playerKnown => _playerKnown;

  /// Hay otra TV en la red a la que pasar lo que se ve.
  List<CastDevice> get otherTvs => [
        for (final d in _tvs)
          if (!_same(d, _device)) d
      ];

  HubClient? _client;
  StreamSubscription<Map<String, dynamic>>? _events;
  Timer? _poller;
  bool _visible = true;
  bool _disposed = false;
  int _turn = 0;

  static bool _same(CastDevice a, CastDevice? b) =>
      b != null &&
      (a.tvId.isNotEmpty && a.tvId == b.tvId ||
          a.host == b.host && a.port == b.port);

  void _set(CompanionPhase phase, [CompanionProblem? problem]) {
    _phase = phase;
    if (phase != CompanionPhase.connecting) _target = null;
    _problem = phase == CompanionPhase.problem ? problem : null;
    _syncPolling();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  // ── Encontrar y conectar ──────────────────────────────────────────────────

  /// Vuelve a la última TV si se puede; si no, busca.
  Future<void> start() async {
    final turn = ++_turn;
    _wrongPin = false;
    _forgotten = false;
    await _drop();
    await _loadTrusted();
    CastDevice? last;
    try {
      last = await memory.last();
    } catch (_) {/* sin memoria: se busca */}
    if (turn != _turn || _disposed) return;
    if (last != null && isTrusted(last)) {
      _device = last;
      _set(CompanionPhase.connecting);
      // A la vez: si la TV cambió de dirección, la búsqueda la encuentra.
      final search = _discover();
      final link = await _connect(last, turn);
      if (link == null) return;
      if (link != HubLink.unreachable) {
        unawaited(search.then((found) {
          if (turn == _turn && !_disposed) {
            _tvs = found;
            _notify();
          }
        }));
        return _after(link, turn);
      }
      final found = await search;
      if (turn != _turn || _disposed) return;
      _tvs = found;
      final moved = _find(found, last);
      if (moved != null) return _open(moved, turn);
      return _set(CompanionPhase.problem, await _whyMissing(known: true));
    }
    await search();
  }

  /// Busca las TV de la red y, si solo hay una ya emparejada, entra en ella.
  Future<void> search() async {
    final turn = ++_turn;
    _wrongPin = false;
    _forgotten = false;
    await _drop();
    _device = null;
    _set(CompanionPhase.searching);
    await _loadTrusted();
    final found = await _discover();
    if (turn != _turn || _disposed) return;
    _tvs = found;
    if (found.isEmpty) {
      return _set(CompanionPhase.problem, await _whyMissing(known: false));
    }
    final trusted = [for (final d in found) if (isTrusted(d)) d];
    if (found.length == 1 && trusted.length == 1) {
      return _open(found.single, turn);
    }
    _set(CompanionPhase.choosing);
  }

  /// La lista de TV, para cambiar de una a otra.
  Future<void> showTvs() async {
    final turn = ++_turn;
    await _drop();
    _set(CompanionPhase.searching);
    await _loadTrusted();
    final found = await _discover();
    if (turn != _turn || _disposed) return;
    _tvs = found;
    if (found.isEmpty) {
      return _set(CompanionPhase.problem, await _whyMissing(known: false));
    }
    _set(CompanionPhase.choosing);
  }

  Future<void> choose(CastDevice tv) => _open(tv, ++_turn);

  /// «No veo mi TV»: entra en la que contesta en la dirección que ella enseña
  /// en Ajustes, igual que al elegirla de la lista. false si no es una
  /// dirección.
  bool chooseAddress(String text) {
    final tv = castDeviceAtAddress(text);
    if (tv == null) return false;
    unawaited(choose(tv));
    return true;
  }

  Future<void> _loadTrusted() async {
    try {
      _trusted = await newClient().trust.ids();
    } catch (_) {
      _trusted = const {};
    }
  }

  Future<List<CastDevice>> _discover() async {
    try {
      final found = await discover();
      return found
        ..sort((a, b) {
          final t = (isTrusted(b) ? 1 : 0) - (isTrusted(a) ? 1 : 0);
          return t != 0
              ? t
              : a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
    } catch (_) {
      return [];
    }
  }

  CastDevice? _find(List<CastDevice> found, CastDevice wanted) {
    for (final d in found) {
      if (wanted.tvId.isNotEmpty && d.tvId == wanted.tvId) return d;
    }
    return null;
  }

  Future<CompanionProblem> _whyMissing({required bool known}) async {
    var wifi = true;
    try {
      wifi = await isOnWifi?.call() ?? true;
    } catch (_) {/* no se sabe: se supone que sí */}
    if (!wifi) return CompanionProblem.noWifi;
    return known ? CompanionProblem.unreachable : CompanionProblem.noTv;
  }

  Future<void> _open(CastDevice tv, int turn) async {
    await _drop();
    if (turn != _turn || _disposed) return;
    _device = tv;
    _wrongPin = false;
    _forgotten = false;
    _set(CompanionPhase.connecting);
    final link = await _connect(tv, turn);
    if (link != null) await _after(link, turn);
  }

  /// Abre el canal con [tv]. null = ya no interesa (se eligió otra cosa).
  Future<HubLink?> _connect(CastDevice tv, int turn) async {
    final hadPass = isTrusted(tv);
    final client = newClient();
    final link = await client.connect(tv);
    if (turn != _turn || _disposed) {
      unawaited(client.close());
      return null;
    }
    if (link == HubLink.unreachable) {
      unawaited(client.close());
      return link;
    }
    _client = client;
    _device = client.device ?? tv;
    _forgotten = link == HubLink.needsPin && hadPass;
    return link;
  }

  Future<void> _after(HubLink link, int turn) async {
    switch (link) {
      case HubLink.needsPin:
        _set(CompanionPhase.pin);
      case HubLink.unreachable:
        _set(CompanionPhase.problem, await _whyMissing(known: true));
      case HubLink.unsupported:
        await _drop();
        _set(CompanionPhase.problem, CompanionProblem.outdated);
      case HubLink.ready:
        await _enter(turn);
    }
  }

  /// Emparejado: comprueba que la TV atiende al compañero y empieza.
  Future<void> _enter(int turn) async {
    final client = _client;
    if (client == null) return;
    final first = await _call(client, TextCommands.state, const {}, fastReply);
    if (turn != _turn || _disposed) return;
    switch (first.error) {
      case CommandError.unknown:
        // Sabe de órdenes, pero no de estas: su Rensi es anterior.
        await _drop();
        return _set(CompanionPhase.problem, CompanionProblem.outdated);
      case CommandError.off:
        await _drop();
        return _set(CompanionPhase.problem, CompanionProblem.off);
      case CommandError.forbidden:
        await _drop();
        return _set(CompanionPhase.problem, CompanionProblem.denied);
      case CompanionLocal.unreachable || CompanionLocal.timeout:
        await _drop();
        return _set(CompanionPhase.problem, CompanionProblem.unreachable);
    }
    if (first.ok) _takeText(first.data, fromTv: true);
    final device = _device;
    if (device != null) {
      unawaited(memory.remember(device).catchError((_) {}));
      if (device.tvId.isNotEmpty) _trusted = {..._trusted, device.tvId};
    }
    _listen(client);
    _set(CompanionPhase.ready);
    unawaited(_poll());
    unawaited(_subscribe(client));
  }

  bool _subscribed = false;

  /// Pide a la TV que avise de lo que cambia; si no sabe, se sigue
  /// preguntando cada [pollEvery].
  Future<void> _subscribe(HubClient client) async {
    final r = await _call(
        client,
        'events.subscribe',
        const {
          'topics': ['player', 'text']
        },
        fastReply);
    if (!identical(client, _client) || _disposed) return;
    _subscribed = r.ok;
    if (r.ok) {
      _poller?.cancel();
      _poller = null;
      _syncPolling();
    }
  }

  /// El código que enseña la TV.
  Future<void> submitPin(String pin) async {
    final client = _client;
    if (client == null || _phase != CompanionPhase.pin) return;
    final turn = _turn;
    _wrongPin = false;
    _set(CompanionPhase.connecting);
    final link = await client.pair(pin.trim());
    if (turn != _turn || _disposed) return;
    if (link == null) {
      _wrongPin = true;
      return _set(CompanionPhase.pin);
    }
    _forgotten = false;
    _device = client.device ?? _device;
    final move = _move;
    if (move == null) return _after(link, turn);
    // Era el código de la otra TV, para pasarle lo que se ve.
    _move = null;
    if (link == HubLink.ready) {
      _moveResult = await _finishMove(move, turn);
    } else {
      _moveResult = link == HubLink.unsupported
          ? HandoffCode.unsupported
          : CompanionLocal.unreachable;
      unawaited(move.to.close());
      _client = move.from;
      _device = move.fromTv;
      _listen(move.from);
      _set(CompanionPhase.ready);
      unawaited(_poll());
    }
    _notify();
  }

  void _listen(HubClient client) {
    unawaited(_events?.cancel());
    _events = client.events.listen((e) {
      final data = e['d'];
      if (data is! Map) return;
      final d = Map<String, dynamic>.from(data);
      switch (e['ev']) {
        case 'player':
          // El aviso dice que algo cambió y lo esencial; lo demás (si hay
          // siguiente, si está guardado) se pregunta.
          final p = _player;
          if (d.isEmpty || d['code'] == CompanionCode.nothing) {
            if (_takePlayer(null)) _notify();
          } else if (p != null && _held == null) {
            _player = p.copyWith(
              playing: d['playing'] is bool ? d['playing'] as bool : null,
              posMs: d['pos'] is num ? (d['pos'] as num).toInt() : null,
            );
            _notify();
          }
          unawaited(_poll());
        case 'text':
          if (!_typingNow && _takeText(d, fromTv: true)) _notify();
      }
    });
  }

  Future<void> _drop() async {
    _poller?.cancel();
    _poller = null;
    _typing?.cancel();
    _typing = null;
    _pendingText = null;
    final events = _events, client = _client, move = _move;
    _events = null;
    _client = null;
    _move = null;
    if (move != null) unawaited(move.from.close());
    _text = null;
    _textKnown = false;
    _player = null;
    _playerKnown = false;
    _subscribed = false;
    // Sin esperar: cerrar un canal que ya no contesta puede no acabar nunca,
    // y nada de lo que sigue depende de ello.
    _quiet(events?.cancel());
    _quiet(client?.close());
  }

  static void _quiet(Future<void>? closing) {
    if (closing != null) unawaited(closing.catchError((_) {}));
  }

  // ── Órdenes ───────────────────────────────────────────────────────────────

  Future<TvReply> _call(HubClient client, String name,
      Map<String, dynamic> args, Duration within) async {
    try {
      return TvReply.fromResult(await client.call(name, args).timeout(within,
          onTimeout: () => const {'ok': false, 'e': CompanionLocal.timeout}));
    } catch (_) {
      return const TvReply.error(CompanionLocal.unreachable);
    }
  }

  /// La TV no contestó. Un «no» suyo (`rejected`: lo dijeron con el mando)
  /// es una respuesta, no una caída.
  static bool _lost(TvReply r) =>
      r.error == CompanionLocal.unreachable ||
      r.error == CompanionLocal.timeout;

  /// Pide [name] a la TV. No lanza. Si la TV no contesta intenta recuperar la
  /// conexión y, con [repeatable], repite la orden una vez.
  ///
  /// [repeatable] solo para órdenes que dan lo mismo hechas dos veces
  /// (escribir el texto entero, pausar con `play` explícito, saltar a una
  /// posición); nunca para una tecla.
  Future<TvReply> send(
    String name, [
    Map<String, dynamic> args = const {},
    bool repeatable = false,
    bool slow = false,
    Duration? within,
  ]) async {
    final client = _client;
    if (client == null || _phase == CompanionPhase.problem) {
      return const TvReply.error(CompanionLocal.unreachable);
    }
    if (_phase == CompanionPhase.reconnecting) {
      if (!await (_reconnecting ?? Future.value(false))) {
        return const TvReply.error(CompanionLocal.unreachable);
      }
      return send(name, args, repeatable, slow, within);
    }
    if (_phase != CompanionPhase.ready) {
      return const TvReply.error(CompanionLocal.unreachable);
    }
    final wait = within ?? (slow ? slowReply : fastReply);
    final reply = await _call(client, name, args, wait);
    if (!_lost(reply) || _disposed) return _seen(reply);
    if (!identical(client, _client)) {
      return const TvReply.error(CompanionLocal.unreachable);
    }
    if (!await _reconnect()) {
      return const TvReply.error(CompanionLocal.unreachable);
    }
    if (!repeatable) return const TvReply.error(CompanionLocal.timeout);
    final again = _client;
    if (again == null) return const TvReply.error(CompanionLocal.unreachable);
    return _seen(await _call(again, name, args, wait));
  }

  /// Lo que una respuesta cualquiera enseña del estado de la TV.
  TvReply _seen(TvReply reply) {
    if (_phase == CompanionPhase.ready) {
      // Apagaron la función, o le quitaron el permiso, con el móvil conectado.
      final problem = switch (reply.error) {
        CommandError.off => CompanionProblem.off,
        CommandError.forbidden => CompanionProblem.denied,
        _ => null,
      };
      if (problem != null) {
        unawaited(_drop().then((_) => _set(CompanionPhase.problem, problem)));
      }
    }
    return reply;
  }

  Future<bool>? _reconnecting;

  /// Recupera la conexión con la misma TV. true si quedó lista.
  Future<bool> _reconnect() => _reconnecting ??= _doReconnect().whenComplete(() {
        _reconnecting = null;
      });

  Future<bool> _doReconnect() async {
    final tv = _device;
    if (tv == null) return false;
    final turn = ++_turn;
    final typed = _pendingText;
    await _drop();
    _pendingText = typed;
    if (_disposed) return false;
    _set(CompanionPhase.reconnecting);
    var link = await _connect(tv, turn);
    if (link == null) return false;
    if (link == HubLink.unreachable) {
      // Puede haber cambiado de dirección al despertar.
      final found = await _discover();
      if (turn != _turn || _disposed) return false;
      if (found.isNotEmpty) _tvs = found;
      final moved = _find(found, tv);
      if (moved != null) {
        link = await _connect(moved, turn);
        if (link == null) return false;
      }
    }
    await _after(link, turn);
    if (_phase == CompanionPhase.ready && _pendingText != null) _pumpText();
    return turn == _turn && _phase == CompanionPhase.ready;
  }

  /// Reintenta desde un problema: vuelve a la TV que había o busca.
  Future<void> retry() => _device != null && isTrusted(_device!)
      ? _open(_device!, ++_turn).then((_) async {
          if (_phase == CompanionPhase.problem &&
              _problem == CompanionProblem.unreachable) {
            // No contesta donde estaba: quizá cambió de dirección.
            final tv = _device!;
            final turn = _turn;
            final found = await _discover();
            if (turn != _turn || _disposed) return;
            _tvs = found;
            final moved = _find(found, tv);
            if (moved != null) await _open(moved, ++_turn);
          }
        })
      : search();

  // ── Sondeo y ciclo de vida ────────────────────────────────────────────────

  /// La pantalla se ve (true) o la app pasó a segundo plano (false). Al
  /// volver comprueba que la TV sigue ahí antes de que se pulse nada.
  void setVisible(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    _syncPolling();
    if (visible && _phase == CompanionPhase.ready) unawaited(_poll());
  }

  void _syncPolling() {
    final wanted = _visible && _phase == CompanionPhase.ready && !_disposed;
    if (!wanted) {
      _poller?.cancel();
      _poller = null;
    } else {
      // Siempre a este ritmo: es también lo que descubre que la TV se apagó
      // (como mucho [pollEvery] + [fastReply] después).
      _poller ??= Timer.periodic(pollEvery, (_) => unawaited(_poll()));
    }
  }

  /// El sondeo en curso, si lo hay.
  Future<void>? _polling;

  /// Corre mientras se está escribiendo (y un poco después).
  Timer? _typedRecently;

  bool get _typingNow =>
      _pendingText != null || _sendingText || _typedRecently != null;

  /// Pregunta a la TV qué se ve y qué campo tiene. Uno a la vez: si ya hay
  /// uno en marcha, es ese.
  Future<void> _poll() {
    if (_phase != CompanionPhase.ready) return Future.value();
    return _polling ??= _doPoll().whenComplete(() => _polling = null);
  }

  int _polls = 0;

  Future<void> _doPoll() async {
    {
      var changed = false;
      final state = await send(PlaybackCommands.state, const {}, true);
      if (_phase != CompanionPhase.ready) return;
      if (state.ok) {
        changed = _takePlayer(state.data);
      } else if (state.error == CompanionCode.nothing) {
        changed = _takePlayer(null);
      }
      // Mientras se escribe manda el móvil: no se pisa con lo que diga la TV.
      // Con avisos de la TV, el campo solo se repasa de vez en cuando.
      final textDue = !_subscribed || !_textKnown || _polls++ % 3 == 0;
      if (textDue && !_typingNow) {
        final text = await send(TextCommands.state, const {}, true);
        if (text.ok && !_typingNow) {
          changed = _takeText(text.data, fromTv: true) || changed;
        }
      }
      // Solo si algo cambió: una pantalla quieta no se repinta cada segundo.
      if (changed) _notify();
    }
  }

  /// Pregunta ya (tras una orden que cambia lo que se ve).
  Future<void> refresh() async {
    // El que estuviera en marcha pudo preguntar antes del cambio.
    await _polling;
    await _poll();
  }

  /// Corre justo después de pulsar: lo que diga la TV puede ser de antes.
  Timer? _held;

  String _playerSeen = '';

  /// Apunta lo que se ve. true si cambió algo que se pinta.
  bool _takePlayer(Map<String, dynamic>? wire) {
    final first = !_playerKnown;
    _playerKnown = true;
    if (wire == null) {
      final had = _player != null;
      _player = null;
      _playerSeen = '';
      return had || first;
    }
    final next = TvPlayer.fromWire(wire);
    // Justo después de pulsar, lo que diga la TV puede ser de antes.
    final held = _held != null;
    final old = _player;
    _player = held && old != null
        ? next.copyWith(playing: old.playing, posMs: old.posMs, rate: old.rate)
        : next;
    final seen = held ? _playerSeen : jsonEncode(wire);
    final changed = seen != _playerSeen || old == null;
    _playerSeen = seen;
    return changed || first;
  }

  void _hold() {
    _held?.cancel();
    _held = Timer(const Duration(milliseconds: 1200), () => _held = null);
  }

  /// Apunta el campo de la TV. true si cambió.
  bool _takeText(Map<String, dynamic> wire, {required bool fromTv}) {
    final next = TvTextField.fromWire(wire);
    final old = _text;
    final first = !_textKnown;
    _textKnown = true;
    _text = next;
    final changed = (next == null) != (old == null) ||
        next != null &&
            (!next.sameFieldAs(old) ||
                next.value != old?.value ||
                next.canSubmit != old?.canSubmit ||
                next.maxLength != old?.maxLength);
    if (fromTv && changed) _textRevision++;
    return changed || first;
  }

  // ── Escribir ──────────────────────────────────────────────────────────────

  String? _pendingText;
  bool _sendingText = false;
  /// Corre entre un envío y el siguiente ([typingGap], o más si la TV frenó).
  Timer? _typing;
  String? _typeError;

  /// Por qué no llegó lo último escrito (`no_field`, `secret`, `locked`…), o
  /// null si llegó.
  String? get typeError => _typeError;

  /// Hay texto escrito que aún no confirmó la TV.
  bool get typingPending => _pendingText != null || _sendingText;

  /// El texto entero del campo, tal como queda en el móvil. Se envía el
  /// último: lo intermedio se puede saltar.
  void type(String value) {
    _pendingText = value;
    _typedRecently?.cancel();
    _typedRecently =
        Timer(const Duration(seconds: 2), () => _typedRecently = null);
    _pumpText();
  }

  void _pumpText() {
    if (_sendingText || _pendingText == null || _disposed) return;
    // Dentro de la pausa entre envíos: saldrá al acabar.
    if (_typing != null) return;
    unawaited(_sendText());
  }

  void _gap(Duration wait) {
    _typing?.cancel();
    _typing = Timer(wait, () {
      _typing = null;
      _pumpText();
    });
  }

  Future<void> _sendText() async {
    final value = _pendingText;
    if (value == null) return;
    _pendingText = null;
    _sendingText = true;
    _gap(typingGap);
    final reply = await send(TextCommands.set, {'value': value}, true);
    _sendingText = false;
    if (_disposed) return;
    final before = _typeError;
    if (reply.ok) {
      _typeError = null;
      final old = _text;
      if (old != null && old.echo) {
        // La TV no devuelve lo escrito: dice cuánto quedó tras recortar.
        final len = reply.data['len'];
        _text = old.withValue(len is int && len >= 0 && len < value.length
            ? value.substring(0, len)
            : value);
      }
    } else if (reply.error == CommandError.rate) {
      // El freno de la TV: se espera y se manda lo último.
      _pendingText ??= value;
      _gap(const Duration(milliseconds: 1500));
    } else if (reply.error == CompanionLocal.unreachable ||
        reply.error == CompanionLocal.timeout) {
      // Se conserva para cuando vuelva la conexión.
      _pendingText ??= value;
      _typeError = reply.error;
    } else {
      _typeError = reply.error;
      if (reply.error == CompanionCode.noField) {
        _text = null;
        _textRevision++;
      }
    }
    if (_typeError != before || reply.error == CompanionCode.noField) {
      _notify();
    }
    if (_pendingText != null && _phase == CompanionPhase.ready) _pumpText();
  }

  /// «Intro» en el campo de la TV, después de que llegue lo escrito.
  Future<TvReply> submitText() async {
    _typing?.cancel();
    _typing = null;
    for (var i = 0; i < 40 && (_sendingText || _pendingText != null); i++) {
      if (!_sendingText) {
        _typing?.cancel();
        _typing = null;
        await _sendText();
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      if (_phase != CompanionPhase.ready) break;
    }
    return send(TextCommands.submit);
  }

  // ── Mando y reproducción ──────────────────────────────────────────────────

  Future<TvReply> key(String key) => send(NavCommands.key, {'key': key});

  Future<TvReply> playPause() async {
    final p = _player;
    if (p == null) return const TvReply.error(CompanionCode.nothing);
    final play = !p.playing;
    _player = p.copyWith(playing: play);
    _hold();
    _notify();
    final r = await send(PlaybackCommands.toggle, {'play': play}, true);
    if (!r.ok) unawaited(_poll());
    return r;
  }

  /// Salta [byMs] desde donde va (negativo = atrás).
  Future<TvReply> seekBy(int byMs) {
    final p = _player;
    if (p == null) return Future.value(const TvReply.error(CompanionCode.nothing));
    final max = p.durMs > 0 ? p.durMs : 1 << 40;
    return seekTo((p.posMs + byMs).clamp(0, max));
  }

  Future<TvReply> seekTo(int posMs) async {
    final p = _player;
    if (p == null) return const TvReply.error(CompanionCode.nothing);
    if (p.live) return const TvReply.error(CompanionCode.live);
    _player = p.copyWith(posMs: posMs);
    _hold();
    _notify();
    final r = await send(PlaybackCommands.seek, {'pos': posMs}, true);
    if (!r.ok) unawaited(_poll());
    return r;
  }

  Future<TvReply> nextEpisode() async {
    final r = await send(PlaybackCommands.next);
    unawaited(_poll());
    return r;
  }

  /// Deja de ver en la TV (suelta su conexión con el proveedor).
  Future<TvReply> stop() async {
    final r = await send(PlaybackCommands.stop);
    if (r.ok) {
      _player = null;
      _notify();
    }
    unawaited(_poll());
    return r;
  }

  Future<TvReply> tracks() => send(PlaybackCommands.tracks, const {}, true);

  Future<TvReply> setAudio(String id) =>
      send(PlaybackCommands.audio, {'id': id}, true);

  Future<TvReply> setSubtitle(String id) =>
      send(PlaybackCommands.subtitle, {'id': id}, true);

  Future<TvReply> setSpeed(int hundredths) async {
    final r = await send(PlaybackCommands.speed, {'x': hundredths}, true);
    final p = _player;
    if (r.ok && p != null) {
      _player = p.copyWith(rate: hundredths / 100);
      _hold();
      _notify();
    }
    return r;
  }

  // ── Catálogo ──────────────────────────────────────────────────────────────

  /// «Ver en la TV»: abre [entry] allí, sustituyendo lo que hubiera.
  Future<TvReply> watch(TvEntry entry, {bool resume = true}) async {
    final ref = entry.ref;
    if (ref == null) return const TvReply.error(CommandError.bad);
    final r = await send(SearchCommands.watch, {
      'ref': ref.toJson(),
      if (resume && entry.posMs > 0) 'pos': entry.posMs,
    });
    unawaited(_poll());
    return r;
  }

  Future<TvReply> openDetail(TvEntry entry) =>
      send(SearchCommands.detail, entry.keyArgs);

  Future<TvReply> searchCatalog(String query, String type,
          {int offset = 0, int limit = 20}) =>
      send(SearchCommands.query,
          {'q': query, 'type': type, 'offset': offset, 'limit': limit},
          true, true);

  Future<TvReply> episodesOf(ShowKey show) =>
      send(SearchCommands.episodes, {'show': show.toJson()}, true, true);

  Future<TvReply> continueWatching() =>
      send(LibraryCommands.continueWatching, const {'limit': 20}, true, true);

  Future<TvReply> watchLater() =>
      send(LibraryCommands.later, const {'limit': 60}, true, true);

  /// Pone o quita de «Ver después».
  Future<TvReply> save(Map<String, dynamic> keyArgs, bool on) async {
    final r = await send(LibraryCommands.save, {...keyArgs, 'on': on}, true);
    final p = _player;
    if (r.ok && p != null && keyArgs['ref'] != null) {
      final ref = HandoffRef.fromJson(
          Map<String, dynamic>.from(keyArgs['ref'] as Map));
      if (ref != null && ref.id == p.ref?.id && ref.urlKey == p.ref?.urlKey) {
        _player = p.copyWith(saved: r.data['saved'] == true);
        _notify();
      }
    }
    return r;
  }

  // ── Dos TV ────────────────────────────────────────────────────────────────

  _Move? _move;

  /// Hay un «Pasar a la otra TV» esperando a que se escriba su código.
  bool get moving => _move != null || _target != null;

  /// «Pasar a la otra TV»: abre en [other] lo que se ve aquí, por donde va, y
  /// deja de verlo en esta. Si [other] pide código, se queda en
  /// [CompanionPhase.pin] y termina al escribirlo ([submitPin]).
  ///
  /// Devuelve el código de cómo acabó (`opened` si se pasó).
  Future<String> moveTo(CastDevice other) async {
    final from = _client, fromTv = _device;
    if (from == null || fromTv == null || _phase != CompanionPhase.ready) {
      return CompanionLocal.unreachable;
    }
    if (_same(other, fromTv)) return CompanionLocal.sameTv;
    final now = await send(PlaybackCommands.state, const {}, true);
    if (!now.ok) return now.error!;
    final playing = TvPlayer.fromWire(now.data);
    final ref = playing.ref;
    // La huella de una lista M3U solo vale en la conexión con ESTA TV.
    if (ref == null || ref.id.isEmpty) return CompanionLocal.cannotMove;
    final turn = ++_turn;
    _poller?.cancel();
    _poller = null;
    final to = newClient();
    _target = other;
    _phase = CompanionPhase.connecting;
    _notify();
    final link = await to.connect(other);
    if (turn != _turn || _disposed) {
      unawaited(to.close());
      return CompanionLocal.unreachable;
    }
    final move = _Move(from, fromTv, to, to.device ?? other, ref,
        playing.live ? 0 : playing.posMs);
    switch (link) {
      case HubLink.ready:
        return _finishMove(move, turn);
      case HubLink.needsPin:
        // El código es el de la otra TV: se pide con ella ya como destino.
        _move = move;
        _quiet(_events?.cancel());
        _events = null;
        _client = to;
        _device = move.toTv;
        _wrongPin = false;
        _forgotten = isTrusted(other);
        _set(CompanionPhase.pin);
        return needsPin;
      case HubLink.unsupported:
      case HubLink.unreachable:
        unawaited(to.close());
        _set(CompanionPhase.ready);
        return link == HubLink.unsupported
            ? HandoffCode.unsupported
            : CompanionLocal.unreachable;
    }
  }

  /// Las TV a las que ESTA TV puede pasar lo que se ve (lo hace ella, con su
  /// lista: vale también para listas M3U). null = esta TV no sabe hacerlo o
  /// lo tiene apagado: queda [moveTo].
  Future<List<TvTarget>?> moveTargets() async {
    final r = await send('handoff.targets', const {}, true);
    if (r.ok) return TvTarget.listFromWire(r.data['items']);
    return switch (r.error) {
      'none' => const [],
      CommandError.unknown || CommandError.off || CommandError.forbidden => null,
      _ => const [],
    };
  }

  /// Pide a la TV que pase lo que se ve a [target]. Devuelve `moved` o por
  /// qué no (`no_source`, `parental`, `unreachable`, `failed`, `cannot_move`,
  /// `nothing`, `busy`). Tarda: la TV espera a que allí se vea.
  Future<String> moveVia(TvTarget target) async {
    final client = _client;
    if (client == null || _phase != CompanionPhase.ready) {
      return CompanionLocal.unreachable;
    }
    // Directo, sin el «se cayó → reconecta» de [send]: aquí `unreachable` es
    // la respuesta de la TV sobre la OTRA TV. Si la que no contesta es esta,
    // lo descubre el sondeo de después.
    final r = await _call(
        client, 'handoff.send', {'id': target.id}, const Duration(seconds: 25));
    unawaited(_poll());
    if (!r.ok) return r.error ?? CommandError.failed;
    final code = r.data['code'];
    return code is String ? code : CompanionLocal.moved;
  }

  /// [moveTo] quedó esperando el código de la otra TV.
  static const needsPin = 'needs_pin';

  /// Deja el «Pasar a la otra TV» a medias y vuelve a la TV de antes.
  Future<void> cancelMove() async {
    final move = _move;
    if (move == null) return;
    _move = null;
    ++_turn;
    unawaited(move.to.close());
    _client = move.from;
    _device = move.fromTv;
    _wrongPin = false;
    _forgotten = false;
    _listen(move.from);
    _set(CompanionPhase.ready);
    unawaited(_poll());
  }

  String? _moveResult;

  /// Cómo acabó el último «Pasar a la otra TV» que esperó un código; se lee
  /// una vez.
  String? takeMoveResult() {
    final r = _moveResult;
    _moveResult = null;
    return r;
  }

  Future<String> _finishMove(_Move move, int turn) async {
    final opened = TvReply.fromResult(await move.to.call(SearchCommands.watch, {
      'ref': move.ref.toJson(),
      if (move.posMs > 0) 'pos': move.posMs,
    }).timeout(slowReply,
        onTimeout: () => const {'ok': false, 'e': CompanionLocal.timeout}));
    if (turn != _turn || _disposed) return CompanionLocal.unreachable;
    final code = opened.ok ? HandoffCode.opened : opened.error!;
    // Con PIN parental allí, se abrirá cuando lo escriban: también se pasa.
    final moved = opened.ok || code == HandoffCode.parental;
    _quiet(_events?.cancel());
    _events = null;
    if (!moved) {
      unawaited(move.to.close());
      _client = move.from;
      _device = move.fromTv;
      _listen(move.from);
      _set(CompanionPhase.ready);
      unawaited(_poll());
      return code;
    }
    // La cuenta tiene pocas conexiones: la de antes suelta la suya.
    if (opened.ok) {
      try {
        await move.from
            .call(PlaybackCommands.stop)
            .timeout(fastReply, onTimeout: () => const {});
      } catch (_) {/* si no contesta, ya la sustituyó la otra */}
    }
    unawaited(move.from.close());
    _client = move.to;
    _device = move.toTv;
    _text = null;
    _textKnown = false;
    _player = null;
    _playerKnown = false;
    await _enter(turn);
    return code;
  }

  @override
  void dispose() {
    _disposed = true;
    _turn++;
    _poller?.cancel();
    _typing?.cancel();
    _typedRecently?.cancel();
    _held?.cancel();
    unawaited(_events?.cancel());
    unawaited(_client?.close());
    unawaited(_move?.from.close());
    super.dispose();
  }
}

class _Move {
  const _Move(this.from, this.fromTv, this.to, this.toTv, this.ref, this.posMs);
  final HubClient from;
  final CastDevice fromTv;
  final HubClient to;
  final CastDevice toTv;
  final HandoffRef ref;
  final int posMs;
}
