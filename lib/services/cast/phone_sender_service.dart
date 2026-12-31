// Emisor de casting del móvil: el canal de cast_sender_channel.dart más el
// descubrimiento de TVs por mDNS (bonsoir).
import 'dart:async';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';

import 'cast_lan_address.dart';
import 'cast_protocol.dart';
import 'cast_sender_channel.dart';

export 'cast_sender_channel.dart';

/// La TV anunciada, con la dirección que resolvió el sistema y las que ella dice
/// tener. null si no hay ninguna.
CastDevice? castDeviceFrom(
    String name, String? host, int port, Map<String, String> attributes) {
  final hosts = {
    if (host != null && host.isNotEmpty) host,
    for (final ip in (attributes['ip'] ?? '').split(',').take(8))
      if (InternetAddress.tryParse(ip) case final a? when isPrivateIPv4(a)) ip,
  }.toList();
  if (hosts.isEmpty) return null;
  return CastDevice(
    name: name,
    host: hosts.first,
    port: port,
    tvId: attributes['id'] ?? '',
    otherHosts: hosts.sublist(1),
  );
}

class PhoneSenderService extends CastSenderChannel {
  /// Margen para que respondan las demás TV cuando ya apareció una.
  static const _settle = Duration(milliseconds: 1200);

  /// Descubre TVs anunciando [kCastServiceType] durante [timeout] como mucho:
  /// termina antes si ya hay alguna y dejan de aparecer nuevas.
  Future<List<CastDevice>> discover(
      {Duration timeout = const Duration(seconds: 4)}) async {
    final discovery = BonsoirDiscovery(type: kCastServiceType);
    await discovery.ready;
    final found = <String, CastDevice>{};
    final done = Completer<void>();
    Timer? settle;
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    final sub = discovery.eventStream!.listen((event) async {
      if (event.type == BonsoirDiscoveryEventType.discoveryServiceFound) {
        await event.service!.resolve(discovery.serviceResolver);
      } else if (event.type ==
          BonsoirDiscoveryEventType.discoveryServiceResolved) {
        final s = event.service!;
        final json = s.toJson();
        final host = (json['service.host'] ?? json['host']) as String?;
        final tv = castDeviceFrom(s.name, host, s.port, s.attributes);
        if (tv == null) return;
        // Por identidad: el sistema puede avisar una vez por cada red.
        found[tv.tvId.isEmpty ? s.name : tv.tvId] = tv;
        settle?.cancel();
        settle = Timer(_settle, finish);
      }
    });
    final limit = Timer(timeout, finish);
    await discovery.start();
    await done.future;
    limit.cancel();
    settle?.cancel();
    await sub.cancel();
    await discovery.stop();
    return found.values.toList();
  }
}
