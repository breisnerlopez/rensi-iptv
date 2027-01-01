// «Enviar a…» y «Traer aquí» desde este aparato: busca los demás, se empareja
// con el elegido y hace el relevo. La pantalla (handoff_sheet.dart) solo pinta
// lo que hay aquí.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/cast/cast_handoff.dart';
import '../services/cast/cast_protocol_v2.dart';
import '../services/cast/cast_sender_channel.dart' show CastDevice;
import '../services/cast/handoff_client.dart';

enum HandoffMode { send, bring }

enum HandoffPhase {
  searching,

  /// Lista de aparatos (vacía = no se encontró ninguno).
  devices,
  connecting,

  /// Esperando el código que enseña el otro aparato.
  pin,

  /// Emparejado: pidiendo el relevo.
  working,
  done,
}

/// Cómo acabó, para decirlo con todas las letras.
class HandoffOutcome {
  final String code;
  final String device;
  final String title;
  const HandoffOutcome(this.code, {this.device = '', this.title = ''});

  bool get ok => !HandoffCode.isFailure(code);
}

class HandoffController extends ChangeNotifier {
  HandoffController({
    required this.mode,
    required this.discover,
    required this.newClient,
    required this.host,
    this.draft,
    this.positionMs,
    this.stopLocal,
    this.ownId = '',
  }) : assert(mode == HandoffMode.bring || draft != null);

  final HandoffMode mode;
  final Future<List<CastDevice>> Function() discover;
  final HandoffClient Function() newClient;
  final HandoffHost host;

  /// Qué se envía (solo en [HandoffMode.send]).
  final HandoffDraft? draft;

  /// Por dónde va lo que se ve aquí. null = no se está viendo (ficha).
  final int Function()? positionMs;

  /// Cierra el reproductor de aquí y suelta su conexión. null = no hay.
  final Future<void> Function()? stopLocal;

  /// Id con el que este aparato se anuncia, para no ofrecerse a sí mismo.
  final String ownId;

  HandoffPhase _phase = HandoffPhase.searching;
  HandoffPhase get phase => _phase;

  List<CastDevice> _devices = const [];
  List<CastDevice> get devices => _devices;

  Set<String> _trusted = const {};
  bool isTrusted(CastDevice d) => d.tvId.isNotEmpty && _trusted.contains(d.tvId);

  CastDevice? _device;
  CastDevice? get device => _device;

  bool _wrongPin = false;
  bool get wrongPin => _wrongPin;

  HandoffOutcome? _outcome;
  HandoffOutcome? get outcome => _outcome;

  /// «Seguir viendo aquí también»: por defecto, enviar deja de reproducir aquí
  /// para no ocupar dos conexiones de la cuenta.
  bool get keepPlaying => _keepPlaying;
  bool _keepPlaying = false;
  set keepPlaying(bool v) {
    _keepPlaying = v;
    notifyListeners();
  }

  /// Hay algo sonando aquí que el envío puede parar.
  bool get canStopLocal => mode == HandoffMode.send && stopLocal != null;

  HandoffClient? _client;
  int _turn = 0;
  bool _disposed = false;

  void _set(HandoffPhase p) {
    _phase = p;
    if (!_disposed) notifyListeners();
  }

  /// Busca los aparatos con la app en la red.
  Future<void> start() async {
    final turn = ++_turn;
    _outcome = null;
    _wrongPin = false;
    _set(HandoffPhase.searching);
    await _client?.close();
    var found = const <CastDevice>[];
    try {
      _trusted = await newClient().trust.ids();
    } catch (_) {
      _trusted = const {};
    }
    try {
      found = await discover();
    } catch (_) {/* sin búsqueda: lista vacía, queda escribir la dirección */}
    if (turn != _turn || _disposed) return;
    _devices = [
      for (final d in found)
        if (ownId.isEmpty || d.tvId != ownId) d
    ]..sort((a, b) {
        final t = (isTrusted(b) ? 1 : 0) - (isTrusted(a) ? 1 : 0);
        return t != 0 ? t : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    _set(HandoffPhase.devices);
  }

  /// «192.168.1.50» o «192.168.1.50:41000», como lo enseña el otro en Ajustes.
  /// false si no es una dirección.
  bool chooseAddress(String text) {
    final uri = Uri.tryParse('tcp://${text.trim()}');
    if (uri == null || uri.host.isEmpty || uri.path.isNotEmpty) return false;
    if (!RegExp(r'^[\w.-]+$').hasMatch(uri.host)) return false;
    unawaited(choose(CastDevice(
      name: uri.host,
      host: uri.host,
      port: uri.hasPort ? uri.port : kCastDefaultPort,
    )));
    return true;
  }

  Future<void> choose(CastDevice device) async {
    final turn = ++_turn;
    _device = device;
    _wrongPin = false;
    _set(HandoffPhase.connecting);
    final client = _client = newClient();
    final link = await client.connect(device);
    if (turn != _turn || _disposed) return unawaited(client.close());
    _device = client.device ?? device;
    if (ownId.isNotEmpty && client.peerId == ownId) {
      return _finish(HandoffCode.self);
    }
    await _after(link, turn);
  }

  Future<void> submitPin(String pin) async {
    final client = _client;
    if (client == null || _phase != HandoffPhase.pin) return;
    final turn = _turn;
    _wrongPin = false;
    _set(HandoffPhase.connecting);
    final link = await client.pair(pin.trim());
    if (turn != _turn || _disposed) return;
    if (link == null) {
      _wrongPin = true;
      return _set(HandoffPhase.pin);
    }
    _device = client.device ?? _device;
    await _after(link, turn);
  }

  Future<void> _after(HandoffLink link, int turn) async {
    switch (link) {
      case HandoffLink.needsPin:
        _set(HandoffPhase.pin);
      case HandoffLink.unreachable:
        await _finish(HandoffCode.unreachable);
      case HandoffLink.unsupported:
        await _finish(HandoffCode.unsupported);
      case HandoffLink.ready:
        _set(HandoffPhase.working);
        final String code;
        try {
          code = mode == HandoffMode.send ? await _send() : await _bring();
        } catch (_) {
          if (turn == _turn) await _finish(HandoffCode.rejected);
          return;
        }
        if (turn == _turn) await _finish(code);
    }
  }

  Future<String> _send() async {
    final client = _client!, draft = this.draft!;
    final stop = _keepPlaying ? null : stopLocal;
    final pos = positionMs?.call() ?? 0;
    // En pausa mientras contesta: si no puede abrirlo, aquí sigue.
    if (stop != null) host.pauseLocal();
    final HandoffReply reply;
    try {
      reply = await client.push(await client.seal(draft), posMs: pos);
    } catch (_) {
      if (stop != null) host.resumeLocal();
      rethrow;
    }
    if (reply.code == HandoffCode.opened) {
      await stop?.call(); // suelta la conexión con el proveedor
    } else if (stop != null) {
      host.resumeLocal();
    }
    return reply.code;
  }

  String _title = '';

  Future<String> _bring() async {
    final client = _client!;
    final now = await client.pull();
    final ref = now.ref;
    if (now.code != HandoffCode.playing || ref == null) {
      return now.code == HandoffCode.playing ? HandoffCode.nothing : now.code;
    }
    _title = ref.seriesTitle.isNotEmpty
        ? '${ref.seriesTitle} · ${ref.title}'
        : ref.title;
    final urlKey = await client.urlKeyer();
    // Antes de tocar nada allí: si aquí no se puede abrir, allí sigue.
    final can = await host.canOpen(ref, urlKey);
    if (can != HandoffCode.opened) return can;
    // Primero suelta él la conexión; si no contesta, se abre igualmente.
    await client.release();
    return host.open(ref, posMs: now.posMs, urlKey: urlKey);
  }

  Future<void> _finish(String code) async {
    _outcome = HandoffOutcome(
      code,
      device: _device?.name ?? '',
      title: mode == HandoffMode.send ? (draft?.ref.title ?? '') : _title,
    );
    final client = _client;
    _client = null;
    _set(HandoffPhase.done);
    await client?.close();
  }

  @override
  void dispose() {
    _disposed = true;
    _turn++;
    unawaited(_client?.close());
    super.dispose();
  }
}
