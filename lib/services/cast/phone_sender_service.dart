// Emisor de casting del móvil: el canal de cast_sender_channel.dart más el
// descubrimiento de TVs por mDNS (bonsoir).
import 'dart:async';

import 'package:bonsoir/bonsoir.dart';

import 'cast_protocol.dart';
import 'cast_sender_channel.dart';

export 'cast_sender_channel.dart';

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
        if (host == null) return;
        found[s.name] = CastDevice(
          name: s.name,
          host: host,
          port: s.port,
          tvId: s.attributes['id'] ?? '',
        );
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
