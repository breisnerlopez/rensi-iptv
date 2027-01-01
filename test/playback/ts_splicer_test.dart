import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/ts_splicer.dart';

const _video = 0x100, _audio = 0x101;

/// Un canal de mentira: 25 «fotogramas» por segundo de 8 paquetes de vídeo (el
/// primero con inicio de unidad y PCR), 2 de audio y 1 de relleno; cada 10,
/// PAT. Cada paquete lleva dentro su número de serie.
class _Canal {
  _Canal({this.ccBase = 0, this.reloj0 = 0});

  /// Otro remultiplexado del mismo canal: mismos datos, otros contadores.
  final int ccBase;
  final int reloj0;

  Uint8List paquete(int pid, int cc, int serie, {bool inicio = false, int? pcr}) {
    final p = Uint8List(188)..fillRange(0, 188, 0xff);
    p[0] = 0x47;
    p[1] = (inicio ? 0x40 : 0) | (pid >> 8);
    p[2] = pid & 0xff;
    var at = 4;
    if (pcr != null) {
      p[3] = 0x30 | (cc & 0xf);
      p[4] = 7;
      p[5] = 0x10;
      p[6] = (pcr >> 25) & 0xff;
      p[7] = (pcr >> 17) & 0xff;
      p[8] = (pcr >> 9) & 0xff;
      p[9] = (pcr >> 1) & 0xff;
      p[10] = (pcr & 1) << 7;
      p[11] = 0;
      at = 12;
    } else {
      p[3] = 0x10 | (cc & 0xf);
    }
    ByteData.sublistView(p).setUint32(at, serie);
    for (var i = at + 4; i < 188; i++) {
      p[i] = (serie * 31 + i) & 0xff;
    }
    return p;
  }

  /// Los fotogramas [desde, hasta).
  Uint8List tramo(int desde, int hasta) {
    final out = BytesBuilder();
    for (var f = desde; f < hasta; f++) {
      if (f % 10 == 0) out.add(paquete(0, ccBase + f ~/ 10, 0, inicio: true));
      for (var k = 0; k < 8; k++) {
        out.add(paquete(_video, ccBase + f * 8 + k, f * 16 + k,
            inicio: k == 0,
            pcr: k == 0 ? (reloj0 + f * 3600) % (1 << 33) : null));
      }
      for (var k = 0; k < 2; k++) {
        out.add(paquete(_audio, ccBase + f * 2 + k, f * 16 + 8 + k,
            inicio: k == 0));
      }
      out.add(paquete(0x1fff, 0, 0));
    }
    return out.toBytes();
  }
}

/// Números de serie de vídeo y audio entregados, en orden.
List<int> _series(Uint8List ts, int pid) => [
      for (var i = 0; i + 188 <= ts.length; i += 188)
        if ((((ts[i + 1] & 0x1f) << 8) | ts[i + 2]) == pid)
          ByteData.sublistView(ts, i, i + 188)
              .getUint32(ts[i + 3] & 0x20 != 0 ? 12 : 4),
    ];

/// Saltos del contador de continuidad de [pid].
int _saltos(Uint8List ts, int pid) {
  int? antes;
  var n = 0;
  for (var i = 0; i + 188 <= ts.length; i += 188) {
    if ((((ts[i + 1] & 0x1f) << 8) | ts[i + 2]) != pid) continue;
    final cc = ts[i + 3] & 0xf;
    if (antes != null && cc != (antes + 1) & 0xf) n++;
    antes = cc;
  }
  return n;
}

void main() {
  late List<(String, Map<String, Object>)> pasa;
  late TsSplicer s;
  setUp(() {
    pasa = [];
    s = TsSplicer(onEvent: (e, d) => pasa.add((e, d)));
  });

  Uint8List entrega(Uint8List ts, {int trozo = 1316, int? corta}) {
    final out = BytesBuilder();
    final fin = corta ?? ts.length;
    for (var i = 0; i < fin; i += trozo) {
      out.add(s.add(Uint8List.sublistView(ts, i, min(fin, i + trozo))));
    }
    return out.toBytes();
  }

  test('sin cortes lo entrega todo, lleguen como lleguen los trozos', () {
    final ts = _Canal().tramo(0, 200);
    final r = Random(7);
    final out = BytesBuilder();
    for (var i = 0; i < ts.length;) {
      final n = min(ts.length - i, 1 + r.nextInt(3000));
      out.add(s.add(Uint8List.sublistView(ts, i, i + n)));
      i += n;
    }
    expect(out.toBytes(), ts);
    expect(pasa, isEmpty);
  });

  test('basura por delante: se engancha al primer paquete', () {
    final ts = _Canal().tramo(0, 20);
    final out = s.add(Uint8List.fromList([1, 2, 0x47, 3, ...ts]));
    expect(out, ts);
  });

  test('corte en mitad de un paquete y ráfaga de 15 s ya vistos, idéntica: '
      'sigue justo detrás del último entregado, sin repetir ni perder nada',
      () {
    final canal = _Canal();
    final a = canal.tramo(0, 500); // 20 s
    final out = BytesBuilder()..add(entrega(a, corta: a.length - 100));
    s.cut();
    // La conexión nueva empieza 15 s antes del final y sigue 10 s más.
    out.add(entrega(canal.tramo(125, 750)));
    final todo = out.toBytes();
    final video = _series(todo, _video);
    expect(video, _series(canal.tramo(0, 750), _video));
    expect(_series(todo, _audio).toSet().length, _series(todo, _audio).length);
    expect(_saltos(todo, _video), 0);
    final e = pasa.singleWhere((p) => p.$1 == 'empalme').$2;
    expect(e['modo'], 'exacto');
    expect(e['descartado_ms'], closeTo(15000, 100));
  });

  test('la misma ráfaga con otros contadores (remultiplexada): empalma por '
      'reloj, sin repetir fotogramas y con los contadores seguidos', () {
    final a = _Canal().tramo(0, 500);
    final out = BytesBuilder()..add(entrega(a));
    s.cut();
    out.add(entrega(_Canal(ccBase: 5).tramo(125, 750)));
    final todo = out.toBytes();
    final video = _series(todo, _video);
    expect(video.toSet().length, video.length, reason: 'nada repetido');
    expect([...video]..sort(), video, reason: 'siempre hacia delante');
    expect(video.last, 749 * 16 + 7);
    // Como mucho se pierde el fotograma del cosido.
    expect(750 * 8 - video.length, lessThanOrEqualTo(8));
    expect(_saltos(todo, _video), 0);
    expect(_saltos(todo, _audio), 0);
    final e = pasa.singleWhere((p) => p.$1 == 'empalme').$2;
    expect(e['modo'], 'reloj');
    expect(e['descartado_ms'], closeTo(15000, 100));
  });

  test('la conexión nueva empieza más adelante (hueco de 2 s): pasa desde el '
      'primer inicio de unidad y dice el hueco', () {
    final out = BytesBuilder()..add(entrega(_Canal().tramo(0, 100)));
    s.cut();
    final b = _Canal(ccBase: 3).tramo(150, 200);
    out.add(entrega(Uint8List.sublistView(b, 188 * 3))); // empieza a medias
    final video = _series(out.toBytes(), _video);
    expect(video.first, 0);
    expect(video.contains(150 * 16 + 1), isFalse, reason: 'unidad a medias');
    expect(video.contains(151 * 16), isTrue);
    expect(_saltos(out.toBytes(), _video), 0);
    final e = pasa.singleWhere((p) => p.$1 == 'empalme').$2;
    expect(e['hueco_ms'], closeTo(2000, 100));
  });

  test('el reloj da la vuelta entre medias: sigue siendo hacia delante', () {
    const casiFin = (1 << 33) - 100 * 3600;
    final out = BytesBuilder()
      ..add(entrega(_Canal(reloj0: casiFin).tramo(0, 90)));
    s.cut();
    // 15 fotogramas ya vistos y luego los de después de la vuelta.
    out.add(entrega(_Canal(reloj0: casiFin, ccBase: 2).tramo(75, 140)));
    final video = _series(out.toBytes(), _video);
    expect(video.toSet().length, video.length);
    expect(video.last, 139 * 16 + 7);
    expect(pasa.where((p) => p.$1 == 'discontinuidad'), isEmpty);
  });

  test('un reloj que no tiene nada que ver (otro programa): se deja pasar y '
      'se dice', () {
    final out = BytesBuilder()..add(entrega(_Canal().tramo(0, 100)));
    s.cut();
    out.add(entrega(_Canal(reloj0: 3600 * 90000).tramo(0, 50)));
    expect(pasa.map((p) => p.$1), ['corte', 'discontinuidad']);
    expect(_series(out.toBytes(), _video).length, 100 * 8 + 50 * 8);
    // Y el siguiente corte ya empalma con el reloj nuevo.
    s.cut();
    out.add(entrega(_Canal(reloj0: 3600 * 90000).tramo(25, 80)));
    expect(pasa.last.$1, 'empalme');
  });

  test('dos cortes seguidos, el segundo exacto tras uno por reloj: los '
      'contadores siguen bien', () {
    final out = BytesBuilder()..add(entrega(_Canal().tramo(0, 100)));
    s.cut();
    final b = _Canal(ccBase: 9);
    out.add(entrega(b.tramo(50, 200)));
    s.cut();
    out.add(entrega(b.tramo(120, 300)));
    final todo = out.toBytes();
    final video = _series(todo, _video);
    expect(video.toSet().length, video.length);
    expect(video.last, 299 * 16 + 7);
    expect(_saltos(todo, _video), 0);
    expect(pasa.where((p) => p.$1 == 'empalme').map((p) => p.$2['modo']),
        ['reloj', 'exacto']);
  });

  test('el proveedor reinicia su reloj en cada conexión y emite a su ritmo: '
      'no es una ráfaga, a los 2 s se deja pasar como discontinuidad', () {
    var ahora = 0;
    final t = TsSplicer(
        onEvent: (e, d) => pasa.add((e, d)), clock: () => ahora);
    final out = BytesBuilder()..add(t.add(_Canal().tramo(0, 1000))); // 40 s
    t.cut();
    // Reloj desde cero otra vez, con otros datos, fotograma a fotograma.
    final b = _Canal(ccBase: 7);
    var pasados = 0;
    for (var f = 0; f < 200; f++) {
      ahora = f * 40;
      final o = t.add(_serieNueva(b.tramo(f, f + 1)));
      if (o.isNotEmpty && pasados == 0) pasados = f;
      out.add(o);
    }
    expect(pasa.map((p) => p.$1), ['corte', 'discontinuidad']);
    expect(pasa.last.$2['motivo'], 'reloj_reiniciado');
    expect(pasados, inInclusiveRange(50, 60), reason: 'a los ~2 s');
  });

  test('una ráfaga que llega despacio pero más deprisa que la emisión se '
      'sigue descartando hasta empalmar', () {
    var ahora = 0;
    final t = TsSplicer(
        onEvent: (e, d) => pasa.add((e, d)), clock: () => ahora);
    final canal = _Canal();
    final out = BytesBuilder()..add(t.add(canal.tramo(0, 500)));
    t.cut();
    // 12 s ya vistos a 2 veces el ritmo de emisión: 6 s de reloj.
    for (var f = 200; f < 560; f++) {
      ahora = (f - 200) * 20;
      out.add(t.add(canal.tramo(f, f + 1)));
    }
    expect(pasa.map((p) => p.$1), ['corte', 'empalme']);
    expect(_series(out.toBytes(), _video),
        _series(canal.tramo(0, 560), _video));
  });

  masPruebas();
}

/// Ocho paquetes de relleno idénticos del vídeo (mismo contador): un patrón
/// que se repite tal cual en la emisión.
Uint8List _relleno() {
  final out = BytesBuilder();
  for (var k = 0; k < 8; k++) {
    final p = Uint8List(188)..fillRange(0, 188, 0xff);
    p.setAll(0, [0x47, _video >> 8, _video & 0xff, 0x10 | k]);
    out.add(p);
  }
  return out.toBytes();
}

void masPruebas() {
  test('unos paquetes iguales a los últimos entregados, pero mucho antes en la '
      'ráfaga, no son el punto: se empalma donde toca', () {
    final pasa = <(String, Map<String, Object>)>[];
    final t = TsSplicer(onEvent: (e, d) => pasa.add((e, d)));
    final canal = _Canal();
    final r = _relleno();
    // …relleno en el fotograma 100, y el corte cae justo tras otro en el 400.
    final out = BytesBuilder()
      ..add(t.add(canal.tramo(0, 100)))
      ..add(t.add(r))
      ..add(t.add(canal.tramo(100, 400)))
      ..add(t.add(r));
    t.cut();
    out
      ..add(t.add(canal.tramo(50, 100)))
      ..add(t.add(r))
      ..add(t.add(canal.tramo(100, 400)))
      ..add(t.add(r))
      ..add(t.add(canal.tramo(400, 450)));
    final video = [
      for (final s in _series(out.toBytes(), _video))
        if (s != 0xffffffff) s
    ];
    expect(video, _series(canal.tramo(0, 450), _video));
    expect(pasa.singleWhere((p) => p.$1 == 'empalme').$2['modo'], 'exacto');
  });

  test('una ráfaga de lo ya entregado que llega DESPACIO (a ritmo de emisión) '
      'no se toma por reloj reiniciado: se descarta y empalma, sin repetir', () {
    var ahora = 0;
    final pasa = <(String, Map<String, Object>)>[];
    final t =
        TsSplicer(onEvent: (e, d) => pasa.add((e, d)), clock: () => ahora);
    final canal = _Canal();
    final out = BytesBuilder()..add(t.add(canal.tramo(0, 500)));
    t.cut();
    for (var f = 200; f < 560; f++) {
      ahora = (f - 200) * 40; // 1× : 12 s de ráfaga en 12 s
      out.add(t.add(canal.tramo(f, f + 1)));
    }
    expect(pasa.map((p) => p.$1), ['corte', 'empalme']);
    expect(
        _series(out.toBytes(), _video), _series(canal.tramo(0, 560), _video));
  });
}

/// Los mismos paquetes con otros datos dentro: contenido que no se ha visto.
Uint8List _serieNueva(Uint8List ts) {
  final out = Uint8List.fromList(ts);
  for (var i = 0; i + 188 <= out.length; i += 188) {
    out[i + 187] ^= 0x5a;
    out[i + 100] ^= 0x33;
  }
  return out;
}
