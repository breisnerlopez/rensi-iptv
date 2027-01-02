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
    super.sourceResolver,
    super.deferControl,
    super.onPinChanged,
  });

  BonsoirBroadcast? _broadcast;

  /// Arranca el servidor y el anuncio mDNS. Devuelve el puerto ligado.
  /// [advertise] false = solo servidor (útil en pruebas por loopback).
  ///
  /// Si ya escuchaba, pasa a [addresses] sin cortar a nadie y se anuncia de
  /// nuevo.
  Future<int> start(
      {bool advertise = true,
      int preferredPort = 0,
      List<InternetAddress>? addresses}) async {
    await _silence();
    if (port != 0 && addresses != null) await moveTo(addresses);
    if (port == 0) {
      await startServer(preferredPort: preferredPort, addresses: addresses);
    }
    if (advertise) {
      final broadcast = BonsoirBroadcast(
        service: BonsoirService(
          name: deviceName,
          type: kCastServiceType,
          port: port,
          attributes: {
            'device': deviceName,
            'tls': tls != null ? '1' : '0',
            'id': tvId,
            'pv': '$kCastProtocolVersion',
            // El sistema del teléfono resuelve una sola, y puede no ser la suya.
            'ip': [for (final a in this.addresses.take(8)) a.address].join(','),
          },
        ),
      );
      _broadcast = broadcast;
      await broadcast.ready;
      await broadcast.start();
    }
    return port;
  }

  Future<void> _silence() async {
    final broadcast = _broadcast;
    _broadcast = null;
    try {
      await broadcast?.stop();
    } catch (_) {/* un anuncio que no llegó a arrancar no impide seguir */}
  }

  @override
  Future<void> stop() async {
    await _silence();
    await super.stop();
  }
}
