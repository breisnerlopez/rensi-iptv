// Cliente del servicio de control de otro aparato, por la puerta cifrada: abre
// el canal, se empareja (con el pase guardado o con el código de su pantalla),
// le pide órdenes (`call`) y recibe sus avisos (`events`). Es lo que usan otra
// TV y la app del móvil; la página del navegador va por la puerta HTTP.
//
// Dart puro: el descubrimiento (mDNS) lo pone quien lo usa.
// Contrato: docs/dev/servicio-de-control.md
import 'dart:async';

import '../cast/cast_handoff.dart' show HandoffCode;
import '../cast/cast_lan_address.dart';
import '../cast/cast_protocol_v2.dart';
import '../cast/cast_sender_channel.dart';

/// Quién es este aparato ante el otro.
class HubIdentity {
  final String name;
  final String deviceId;

  /// Huella de la lista activa ([castSourceKey]).
  final String source;

  /// Es una TV (y no un teléfono o una tableta).
  final bool tv;
  const HubIdentity(
      {required this.name,
      required this.deviceId,
      this.source = '',
      this.tv = false});
}

/// Los tokens de los aparatos emparejados (CastTrustStore en la app).
abstract class HubTrust {
  /// Ids de los aparatos ya emparejados.
  Future<Set<String>> ids();
  Future<String?> tokenFor(String deviceId);
  Future<void> save(String deviceId, String token, {String name});
}

/// Cómo quedó el canal tras [HubClient.connect].
enum HubLink {
  /// Emparejado y con relevo: se puede pedir.
  ready,

  /// Hay que escribir el código que enseña su pantalla.
  needsPin,

  /// Emparejado, pero su app no sabe de relevos o los tiene apagados.
  unsupported,

  /// No contesta: dormido, apagado o en otra red.
  unreachable,
}

class HubClient {
  HubClient({
    required this.newChannel,
    required this.trust,
    required this.identity,
    this.attempts = 3,
    this.connectTimeout = const Duration(seconds: 4),
    this.retryPause = const Duration(milliseconds: 600),
    this.replyTimeout = const Duration(seconds: 12),
  });

  final CastSenderChannel Function() newChannel;
  final HubTrust trust;
  final HubIdentity identity;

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

  /// El id con el que el otro aparato se presenta cuando envía él.
  String get peerSenderId => _channel?.peerHello?.senderId ?? '';

  /// Abre el canal con [device] y, si ya es de confianza, se empareja solo.
  Future<HubLink> connect(CastDevice device) async {
    await close();
    CastSenderChannel? channel;
    for (var i = 0; i < attempts && channel == null; i++) {
      if (i > 0) await Future<void>.delayed(retryPause * i);
      final candidate = newChannel()
        ..localHello = CastHello(
          name: identity.name,
          deviceId: identity.deviceId,
          source: identity.source,
          caps: {if (identity.tv) CastCap.isTv},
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
    if (channel == null) return HubLink.unreachable;
    _channel = channel;
    final id = channel.tvId ?? '';
    if (id.isEmpty) return HubLink.needsPin;
    final String? token;
    try {
      token = await trust.tokenFor(id);
    } catch (_) {
      return HubLink.needsPin; // sin almacén: se pide el código
    }
    if (token == null) return HubLink.needsPin;
    final bool ok;
    try {
      ok = await channel.resume(token);
    } catch (_) {
      return HubLink.unreachable;
    }
    return ok ? _afterPairing() : HubLink.needsPin;
  }

  /// Empareja con el código de la pantalla del otro. null = código incorrecto.
  Future<HubLink?> pair(String pin) async {
    final channel = _channel;
    if (channel == null) return HubLink.unreachable;
    final bool ok;
    try {
      ok = await channel.pair(pin);
    } catch (_) {
      return HubLink.unreachable;
    }
    if (!ok) return null;
    final id = channel.tvId ?? '', token = channel.issuedToken;
    if (id.isNotEmpty && token != null) {
      // El pase que ya tenía con él (caducado allí, o se pidió código por
      // otra razón): que lo retire, para no dejar dos entradas en su lista.
      try {
        unawaited(channel.retireOldPass(await trust.tokenFor(id)));
      } catch (_) {}
      try {
        await trust.save(id, token,
            name: peerName.isNotEmpty ? peerName : (_device?.name ?? ''));
      } catch (_) {/* sin almacén: la próxima vez pedirá el código */}
    }
    return _afterPairing();
  }

  HubLink _afterPairing() {
    _device = _device?.named(peerName);
    return (_channel?.peerCommands ?? false)
        ? HubLink.ready
        : HubLink.unsupported;
  }

  /// Pide la orden [name] al otro aparato: `{ok, e?, r?}`. No lanza.
  Future<Map<String, dynamic>> call(String name,
      [Map<String, dynamic> args = const {}]) async {
    final channel = _channel;
    if (channel == null) {
      return const {'ok': false, 'e': HandoffCode.unreachable};
    }
    try {
      return await channel.call(name, args, replyTimeout);
    } catch (_) {
      return const {'ok': false, 'e': HandoffCode.unreachable};
    }
  }

  /// Avisos del otro aparato (`{ev, d}`).
  Stream<Map<String, dynamic>> get events =>
      _channel?.onEvent ?? const Stream.empty();

  /// Huella de una dirección con la clave de esta conexión.
  Future<String> urlKey(String url) => _need().handoffUrlKeyOf(url);

  /// Lo mismo, ya calculable sin esperar.
  Future<String Function(String url)> urlKeyer() async {
    final channel = _need();
    await channel.handoffUrlKeyOf('');
    return channel.handoffUrlKeySync;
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
