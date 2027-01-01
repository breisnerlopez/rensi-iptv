// Lado que pide de un relevo entre aparatos: abre el canal con el otro, se
// empareja (con el token guardado o con el código de su pantalla) y le manda
// «abre esto», «¿qué ves?» o «déjalo». Sirve igual en una TV y en un teléfono.
//
// Dart puro: el descubrimiento (mDNS) lo pone quien lo usa.
import 'dart:async';

import 'cast_handoff.dart';
import 'cast_lan_address.dart';
import 'cast_protocol_v2.dart';
import 'cast_sender_channel.dart';

/// Quién es este aparato ante el otro.
class HandoffIdentity {
  final String name;
  final String deviceId;

  /// Huella de la lista activa ([castSourceKey]).
  final String source;
  const HandoffIdentity(
      {required this.name, required this.deviceId, this.source = ''});
}

/// Los tokens de los aparatos emparejados (CastTrustStore en la app).
abstract class HandoffTrust {
  /// Ids de los aparatos ya emparejados.
  Future<Set<String>> ids();
  Future<String?> tokenFor(String deviceId);
  Future<void> save(String deviceId, String token, {String name});
}

/// Cómo quedó el canal tras [HandoffClient.connect].
enum HandoffLink {
  /// Emparejado y con relevo: se puede pedir.
  ready,

  /// Hay que escribir el código que enseña su pantalla.
  needsPin,

  /// Emparejado, pero su app no sabe de relevos o los tiene apagados.
  unsupported,

  /// No contesta: dormido, apagado o en otra red.
  unreachable,
}

class HandoffClient {
  HandoffClient({
    required this.newChannel,
    required this.trust,
    required this.identity,
    this.attempts = 3,
    this.connectTimeout = const Duration(seconds: 4),
    this.retryPause = const Duration(milliseconds: 600),
    this.replyTimeout = const Duration(seconds: 12),
  });

  final CastSenderChannel Function() newChannel;
  final HandoffTrust trust;
  final HandoffIdentity identity;

  /// Intentos de abrir el canal: un aparato que despierta tarda en contestar.
  /// Acotado: pasado esto se dice que no responde.
  final int attempts;
  final Duration connectTimeout;
  final Duration retryPause;
  final Duration replyTimeout;

  CastSenderChannel? _channel;
  CastDevice? _device;

  CastDevice? get device => _device;

  /// Id del otro aparato, el que da al abrir el canal.
  String get peerId => _channel?.tvId ?? '';

  /// Nombre que dice tener el otro, ya emparejado.
  String get peerName => _channel?.peerHello?.name ?? '';

  /// Abre el canal con [device] y, si ya es de confianza, se empareja solo.
  Future<HandoffLink> connect(CastDevice device) async {
    await close();
    CastSenderChannel? channel;
    for (var i = 0; i < attempts && channel == null; i++) {
      if (i > 0) await Future<void>.delayed(retryPause * i);
      final candidate = newChannel()
        ..localHello = CastHello(
          name: identity.name,
          deviceId: identity.deviceId,
          source: identity.source,
        );
      try {
        final hosts = await castNumericHosts(device.hosts);
        final host = await castReachableHost(hosts, device.port,
            timeout: connectTimeout);
        await candidate
            .connect(host, device.port, secure: device.secure)
            .timeout(connectTimeout + const Duration(seconds: 2));
        _device = device.reachedAt(host);
        channel = candidate;
      } catch (_) {
        unawaited(candidate.close().catchError((_) {}));
      }
    }
    if (channel == null) return HandoffLink.unreachable;
    _channel = channel;
    final id = channel.tvId ?? '';
    if (id.isEmpty) return HandoffLink.needsPin;
    final String? token;
    try {
      token = await trust.tokenFor(id);
    } catch (_) {
      return HandoffLink.needsPin; // sin almacén: se pide el código
    }
    if (token == null) return HandoffLink.needsPin;
    final bool ok;
    try {
      ok = await channel.resume(token);
    } catch (_) {
      return HandoffLink.unreachable;
    }
    return ok ? _afterPairing() : HandoffLink.needsPin;
  }

  /// Empareja con el código de la pantalla del otro. null = código incorrecto.
  Future<HandoffLink?> pair(String pin) async {
    final channel = _channel;
    if (channel == null) return HandoffLink.unreachable;
    final bool ok;
    try {
      ok = await channel.pair(pin);
    } catch (_) {
      return HandoffLink.unreachable;
    }
    if (!ok) return null;
    final id = channel.tvId ?? '', token = channel.issuedToken;
    if (id.isNotEmpty && token != null) {
      try {
        await trust.save(id, token,
            name: peerName.isNotEmpty ? peerName : (_device?.name ?? ''));
      } catch (_) {/* sin almacén: la próxima vez pedirá el código */}
    }
    return _afterPairing();
  }

  HandoffLink _afterPairing() {
    _device = _device?.named(peerName);
    return (_channel?.peerHandoff ?? false)
        ? HandoffLink.ready
        : HandoffLink.unsupported;
  }

  /// La referencia lista para viajar: con la huella de su dirección si la
  /// lista es M3U.
  Future<HandoffRef> seal(HandoffDraft draft) async {
    if (!draft.needsUrlKey) return draft.ref;
    return draft.ref.withUrlKey(await _need().handoffUrlKeyOf(draft.url));
  }

  Future<String> urlKey(String url) => _need().handoffUrlKeyOf(url);

  /// Huella de una dirección con la clave de esta conexión, ya calculable sin
  /// esperar (tras una primera llamada a [urlKey]).
  Future<String Function(String url)> urlKeyer() async {
    final channel = _need();
    await channel.handoffUrlKeyOf('');
    return channel.handoffUrlKeySync;
  }

  Future<HandoffReply> push(HandoffRef ref, {int posMs = 0}) =>
      _ask(HandoffKind.push, ref: ref, posMs: posMs);

  Future<HandoffReply> pull() => _ask(HandoffKind.pull);

  Future<HandoffReply> release() => _ask(HandoffKind.release);

  Future<HandoffReply> _ask(String kind, {HandoffRef? ref, int posMs = 0}) {
    final channel = _channel;
    if (channel == null) {
      return Future.value(const HandoffReply(HandoffCode.unreachable));
    }
    return channel
        .handoff(kind, ref: ref, posMs: posMs, timeout: replyTimeout)
        .catchError((_) => const HandoffReply(HandoffCode.unreachable));
  }

  CastSenderChannel _need() =>
      _channel ?? (throw StateError('sin canal abierto'));

  Future<void> close() async {
    final channel = _channel;
    _channel = null;
    try {
      await channel?.close();
    } catch (_) {/* ya cerrado */}
  }
}
