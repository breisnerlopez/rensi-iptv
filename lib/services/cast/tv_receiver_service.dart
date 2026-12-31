// Receptor de casting de la TV: el servidor de cast_receiver_server.dart más el
// anuncio por mDNS/DNS-SD (bonsoir) para que el móvil lo descubra.
//
// No usa Cast Connect: por eso funciona con la app instalada por sideload (sin
// depender de Google Play). Ver CASTING_ARCHITECTURE.md (opción D).
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';

import 'cast_protocol.dart';
import 'cast_protocol_v2.dart';
import 'cast_receiver_server.dart';

export 'cast_receiver_server.dart';

class TvReceiverService extends CastReceiverServer {
  TvReceiverService({
    required super.deviceName,
    super.pin,
    super.tls,
    super.tvId,
    super.knownTokens,
    super.onIssueToken,
    super.pinMaxAttempts,
    super.pinAttemptWindow,
    super.pinLockoutBase,
    super.pinLockoutMax,
    super.helloBuilder,
    super.onPeerIdentified,
    super.onPinChanged,
  });

  BonsoirBroadcast? _broadcast;

  /// Arranca el servidor y el anuncio mDNS. Devuelve el puerto ligado.
  /// [advertise] false = solo servidor (útil en pruebas por loopback).
  Future<int> start(
      {bool advertise = true,
      int preferredPort = 0,
      InternetAddress? address}) async {
    final bound = port != 0
        ? port
        : await startServer(preferredPort: preferredPort, address: address);
    if (advertise) {
      final broadcast = BonsoirBroadcast(
        service: BonsoirService(
          name: deviceName,
          type: kCastServiceType,
          port: bound,
          attributes: {
            'device': deviceName,
            'tls': tls != null ? '1' : '0',
            'id': tvId,
            'pv': '$kCastProtocolVersion',
          },
        ),
      );
      _broadcast = broadcast;
      await broadcast.ready;
      await broadcast.start();
    }
    return bound;
  }

  @override
  Future<void> stop() async {
    final broadcast = _broadcast;
    _broadcast = null;
    try {
      await broadcast?.stop();
    } catch (_) {/* un anuncio que no llegó a arrancar no impide cerrar */}
    await super.stop();
  }
}
