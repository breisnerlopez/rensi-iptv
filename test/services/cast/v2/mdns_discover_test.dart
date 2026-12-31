import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import '../../../../tool/castqa/mdns_discover.dart';

List<int> _name(String n) => [
      for (final l in n.split('.')) ...[l.length, ...l.codeUnits],
      0
    ];
List<int> _record(List<int> owner, int type, List<int> body) =>
    [...owner, 0, type, 0, 1, 0, 0, 0, 120, 0, body.length, ...body];

void main() {
  test('descubrimiento mDNS: pregunta y respuesta con nombres comprimidos', () {
    const service = '_rensi-cast._tcp.local';
    expect(mdnsQuery(service).sublist(12), [..._name(service), 0, 12, 0, 1]);
    final ptr = _name(service); // en el byte 12
    final packet = [
      0, 0, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 3, //
      ..._record(ptr, 12, [5, ...'Salon'.codeUnits, 0xc0, 12]),
      ..._record([5, ...'Salon'.codeUnits, 0xc0, 12], 33,
          [0, 0, 0, 0, 0xbe, 0x0f, ..._name('tv.local')]),
      ..._record([5, ...'Salon'.codeUnits, 0xc0, 12], 16,
          [5, ...'tls=1'.codeUnits, 4, ...'pv=2'.codeUnits]),
      ..._record(_name('tv.local'), 1, [10, 0, 0, 7]),
    ];
    final tv = parseMdnsAnswer(Uint8List.fromList(packet), service).single;
    expect('${tv.name} ${tv.host} ${tv.port} ${tv.attributes['pv']}',
        'Salon 10.0.0.7 48655 2');
    for (var n = 0; n < packet.length; n++) {
      parseMdnsAnswer(Uint8List.fromList(packet.sublist(0, n)), service);
    }
    parseMdnsAnswer(Uint8List.fromList([...packet.take(12), 0xc0, 12]), service);
  });
}
