// Busca TVs por mDNS desde un equipo de desarrollo, sin plugin de Flutter.
// Pregunta desde un puerto cualquiera, así que la TV contesta directamente aquí
// (RFC 6762 §6.7) y no hace falta el 5353, que suele tenerlo el sistema.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class FoundTv {
  FoundTv(this.name);
  final String name;
  int port = 0;
  String host = '';
  Map<String, String> attributes = {};

  @override
  String toString() =>
      '$name · $host:$port${attributes['tls'] == '0' ? ' · sin TLS' : ''}'
      ' · protocolo ${attributes['pv'] ?? '1'}';
}

Future<List<FoundTv>> discoverTvs(String serviceType,
    {Duration wait = const Duration(seconds: 4)}) async {
  final group = InternetAddress('224.0.0.251');
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  final found = <String, FoundTv>{};
  socket.listen((event) {
    if (event != RawSocketEvent.read) return;
    final d = socket.receive();
    if (d == null) return;
    for (final tv in parseMdnsAnswer(d.data, '$serviceType.local')) {
      if (tv.host.isEmpty) tv.host = d.address.address;
      found[tv.name] = tv;
    }
  });
  final query = mdnsQuery('$serviceType.local');
  final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
  for (var i = 0; i < 2; i++) {
    for (final n in interfaces) {
      try {
        socket.setRawOption(RawSocketOption(RawSocketOption.levelIPv4,
            RawSocketOption.IPv4MulticastInterface, n.addresses.first.rawAddress));
        socket.send(query, group, 5353);
      } catch (_) {/* interfaz sin multidifusión */}
    }
    await Future<void>.delayed(wait ~/ 2);
  }
  socket.close();
  return found.values.toList();
}

/// Pregunta PTR por [name].
Uint8List mdnsQuery(String name) {
  final b = BytesBuilder()..add([0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
  for (final label in name.split('.')) {
    b
      ..addByte(label.length)
      ..add(ascii.encode(label));
  }
  b.add([0, 0, 12, 0, 1]);
  return b.takeBytes();
}

/// Los servicios completos (con puerto) que trae una respuesta.
List<FoundTv> parseMdnsAnswer(Uint8List data, String service) {
  final view = ByteData.sublistView(data);
  final tvs = <String, FoundTv>{};
  final targets = <String, String>{}; // servicio → equipo
  final hosts = <String, String>{}; // equipo → dirección
  try {
    var at = 12;
    (String, int) name(int from) {
      final labels = <String>[];
      var i = from, end = -1;
      for (var hops = 0; hops < 128; hops++) {
        final n = data[i];
        if (n == 0) return (labels.join('.'), end < 0 ? i + 1 : end);
        if (n & 0xc0 == 0xc0) {
          if (end < 0) end = i + 2;
          i = (n & 0x3f) << 8 | data[i + 1];
        } else {
          labels.add(utf8.decode(data.sublist(i + 1, i + 1 + n),
              allowMalformed: true));
          i += 1 + n;
        }
      }
      throw const FormatException('nombre en bucle');
    }

    for (var q = view.getUint16(4); q > 0; q--) {
      at = name(at).$2 + 4;
    }
    final records =
        view.getUint16(6) + view.getUint16(8) + view.getUint16(10);
    for (var r = 0; r < records; r++) {
      final (owner, after) = name(at);
      final type = view.getUint16(after);
      final length = view.getUint16(after + 8);
      final body = after + 10;
      at = body + length;
      final ours = owner.endsWith('.$service');
      FoundTv tv() => tvs.putIfAbsent(owner,
          () => FoundTv(owner.substring(0, owner.length - service.length - 1)));
      if (type == 33 && ours) {
        tv().port = view.getUint16(body + 4);
        targets[owner] = name(body + 6).$1;
      } else if (type == 16 && ours) {
        for (var i = body; i < at; i += 1 + data[i]) {
          final text = utf8.decode(data.sublist(i + 1, i + 1 + data[i]),
              allowMalformed: true);
          final eq = text.indexOf('=');
          if (eq > 0) {
            tv().attributes[text.substring(0, eq)] = text.substring(eq + 1);
          }
        }
      } else if (type == 1 && length == 4) {
        hosts[owner] = data.sublist(body, at).join('.');
      }
    }
  } on Object {
    // Respuesta ajena o cortada: vale lo que se haya entendido.
  }
  for (final e in tvs.entries) {
    e.value.host = hosts[targets[e.key]] ?? '';
  }
  return [for (final tv in tvs.values) if (tv.port > 0) tv];
}
