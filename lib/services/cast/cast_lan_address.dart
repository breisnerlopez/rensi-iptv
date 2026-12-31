// En qué direcciones escucha el receptor: todas las de la red local (cable y
// Wi-Fi a la vez), y solo esas. Escuchar en cualquiera lo dejaría a la vista en
// una VPN, en la red móvil o en una IP pública.
import 'dart:async';
import 'dart:io';

final _wired = RegExp(r'^(eth|en|wlan|wl)');
final _virtual = RegExp(
    r'^(tun|tap|ppp|wg|ipsec|rmnet|ccmni|pdp|wwan|seth_|v4-|clat|zt|tailscale|dummy|docker|br-|veth|virbr|p2p)');

bool isPrivateIPv4(InternetAddress a) {
  final b = a.rawAddress;
  if (b.length != 4) return false;
  return b[0] == 10 ||
      (b[0] == 172 && b[1] >= 16 && b[1] < 32) ||
      (b[0] == 192 && b[1] == 168) ||
      (b[0] == 169 && b[1] == 254);
}

/// Las direcciones privadas de las interfaces de red local, primero cable y
/// Wi-Fi. Las autoasignadas (169.254…) solo si no hay otra.
List<InternetAddress> pickLanAddresses(
    Iterable<(String name, InternetAddress address)> all) {
  final ranked = [
    for (final (name, address) in all)
      if (isPrivateIPv4(address) && !_virtual.hasMatch(name))
        (
          self: address.rawAddress[0] == 169,
          known: _wired.hasMatch(name),
          address: address
        )
  ];
  final self = ranked.every((a) => a.self);
  return {
    for (final known in [true, false])
      for (final a in ranked)
        if (a.known == known && a.self == self) a.address
  }.toList();
}

Future<List<InternetAddress>> castLanAddresses() async {
  try {
    return pickLanAddresses([
      for (final i in await NetworkInterface.list(
          type: InternetAddressType.IPv4, includeLinkLocal: true))
        for (final a in i.addresses) (i.name, a)
    ]);
  } catch (_) {
    return const []; // sin red
  }
}

/// [hosts] como direcciones numéricas. A la TV se puede llegar por un nombre de
/// la red de casa («salon.lan»), pero ella solo atiende a quien la llama por su
/// número: un nombre puede ser una web de fuera haciéndose pasar (DNS
/// rebinding, ver `isLocalHostHeader`). Uno que no se resuelve se deja igual.
Future<List<String>> castNumericHosts(
  List<String> hosts, {
  Future<List<InternetAddress>> Function(String host) lookup =
      InternetAddress.lookup,
}) async {
  final out = <String>{};
  for (final host in hosts) {
    if (InternetAddress.tryParse(host) != null) {
      out.add(host);
      continue;
    }
    try {
      final found =
          await lookup(host).timeout(const Duration(seconds: 3));
      // Primero IPv4, que es lo que anuncia la TV.
      found.sort((a, b) => a.type == b.type
          ? 0
          : a.type == InternetAddressType.IPv4
              ? -1
              : 1);
      out.addAll(found.isEmpty ? [host] : found.map((a) => a.address));
    } on Exception catch (_) {
      out.add(host);
    }
  }
  return out.toList();
}

/// La primera de [hosts] que contesta en [port]: una TV con cable y Wi-Fi tiene
/// dos, y el teléfono quizá solo llega a una.
Future<String> castReachableHost(List<String> hosts, int port,
    {Duration timeout = const Duration(seconds: 3)}) async {
  if (hosts.length == 1) return hosts.single;
  final first = Completer<String>();
  var left = hosts.length;
  for (final host in hosts) {
    unawaited(Socket.connect(host, port, timeout: timeout).then((s) {
      s.destroy();
      if (!first.isCompleted) first.complete(host);
    }, onError: (Object e) {
      if (--left == 0 && !first.isCompleted) first.completeError(e);
    }));
  }
  return first.future;
}
