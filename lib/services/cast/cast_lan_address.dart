// En qué dirección escucha el receptor: solo la de la red local. Escuchar en
// todas lo dejaría a la vista en una VPN, en la red móvil o en una IP pública.
import 'dart:io';

final _wired = RegExp(r'^(eth|en|wlan|wl)');
final _virtual = RegExp(
    r'^(tun|tap|ppp|wg|ipsec|rmnet|ccmni|pdp|dummy|docker|br-|veth|virbr|p2p)');

bool isPrivateIPv4(InternetAddress a) {
  final b = a.rawAddress;
  if (b.length != 4) return false;
  return b[0] == 10 ||
      (b[0] == 172 && b[1] >= 16 && b[1] < 32) ||
      (b[0] == 192 && b[1] == 168) ||
      (b[0] == 169 && b[1] == 254);
}

/// La dirección privada de la mejor interfaz, o null si no hay red local.
InternetAddress? pickLanAddress(
    Iterable<(String name, InternetAddress address)> all) {
  InternetAddress? best;
  var bestRank = 0;
  for (final (name, address) in all) {
    if (!isPrivateIPv4(address) || _virtual.hasMatch(name)) continue;
    final selfAssigned = address.rawAddress[0] == 169;
    final rank = (selfAssigned ? 0 : 2) + (_wired.hasMatch(name) ? 1 : 0) + 1;
    if (rank > bestRank) {
      best = address;
      bestRank = rank;
    }
  }
  return best;
}

Future<InternetAddress?> castLanAddress() async {
  try {
    return pickLanAddress([
      for (final i in await NetworkInterface.list(
          type: InternetAddressType.IPv4, includeLinkLocal: true))
        for (final a in i.addresses) (i.name, a)
    ]);
  } catch (_) {
    return null; // sin red
  }
}
