import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/ts_fields.dart';

/// Veredictos de [bytes] entregado en tramos de [step] bytes.
List<(bool, Map<String, Object>)> mira(Uint8List bytes, {int step = 65536}) {
  final out = <(bool, Map<String, Object>)>[];
  final probe = TsFieldProbe((i, d) => out.add((i, d)));
  for (var at = 0; at < bytes.length; at += step) {
    probe.add(Uint8List.sublistView(
        bytes, at, at + step > bytes.length ? bytes.length : at + step));
  }
  return out;
}

/// Paquetes de [pid] con [payload] (el primero marca principio de unidad).
Uint8List paquetes(int pid, List<int> payload, {bool psi = false}) {
  final data = [if (psi) 0, ...payload];
  final out = BytesBuilder();
  for (var at = 0, first = true; at < data.length; at += 184, first = false) {
    final part = data.sublist(at, at + 184 > data.length ? data.length : at + 184);
    final fill = 184 - part.length;
    out.add([
      0x47,
      (first ? 0x40 : 0) | (pid >> 8),
      pid & 0xff,
      fill > 0 ? 0x30 : 0x10,
      if (fill > 0) fill - 1,
      if (fill > 1) 0,
      for (var i = 2; i < fill; i++) 0xff,
      ...part,
    ]);
  }
  return out.toBytes();
}

/// Tablas de un programa con un vídeo de tipo [type] en el PID 0x100.
Uint8List tablas({int type = 0x1b}) => Uint8List.fromList([
      ...paquetes(0, [0, 0xb0, 13, 0, 1, 0xc1, 0, 0, 0, 1, 0xf0, 0x00, 0, 0, 0, 0],
          psi: true),
      ...paquetes(
          0x1000,
          [2, 0xb0, 18, 0, 1, 0xc1, 0, 0, 0xe1, 0x00, 0xf0, 0, type, 0xe1, 0x00, 0xf0, 0, 0, 0, 0, 0],
          psi: true),
    ]);

/// Código Exp-Golomb sin signo de [v].
String ue(int v) {
  final code = (v + 1).toRadixString(2);
  return '${'0' * (code.length - 1)}$code';
}

/// Una cabecera de secuencia de perfil principal, 1920×1088.
/// [framesOnly] = `frame_mbs_only_flag`.
/// Con [tick] y [escala], declara la cadencia (`timing_info` del VUI).
List<int> sps(
    {required bool framesOnly, bool mbaff = false, int? tick, int? escala}) {
  var text = [
    '01001101', // perfil 77
    '00000000',
    '00101000', // nivel 4.0
    ue(0), // id
    ue(0), // log2_max_frame_num - 4
    ue(2), // tipo de orden de imagen
    ue(4), // referencias
    '0',
    ue(119), // ancho en macrobloques - 1
    ue(framesOnly ? 67 : 33), // alto en unidades - 1
    framesOnly ? '1' : '0',
    if (!framesOnly) mbaff ? '1' : '0',
    '1', // direct_8x8
    '0', // sin recorte
    if (tick == null)
      '0' // sin VUI
    else ...[
      '1',
      '1', '00000001', // proporción 1:1
      '0', // sin sobrebarrido
      '1', '101', '0', '1', '00000001' * 3, // señal de vídeo con color
      '0', // sin posición de croma
      '1', // timing_info
      tick.toRadixString(2).padLeft(32, '0'),
      escala!.toRadixString(2).padLeft(32, '0'),
      '1',
    ],
    '1', // cierre
  ].join();
  while (text.length % 8 != 0) {
    text += '0';
  }
  return [
    for (var i = 0; i < text.length; i += 8)
      int.parse(text.substring(i, i + 8), radix: 2)
  ];
}

/// Una imagen: cabecera PES, delimitador, [head] (la de secuencia) y un trozo.
Uint8List imagen(List<int>? head, {int relleno = 300}) => paquetes(0x100, [
      0, 0, 1, 0xe0, 0, 0, 0x80, 0x80, 5, 0x21, 0, 1, 0, 1,
      0, 0, 0, 1, 9, 0x10,
      if (head != null) ...[0, 0, 0, 1, 0x67, ...head],
      0, 0, 0, 1, 0x65, for (var i = 0; i < relleno; i++) 0x55,
    ]);

Uint8List junta(List<Uint8List> parts) =>
    Uint8List.fromList([for (final p in parts) ...p]);

void main() {
  test('la cabecera declara la cadencia, o no', () {
    H264Sps lee(List<int> b) => H264Sps.parse(Uint8List.fromList(b))!;
    expect(lee(sps(framesOnly: true)).fps, isNull);
    expect(lee(sps(framesOnly: true, tick: 1001, escala: 60000)).fps,
        closeTo(29.97, 0.001));
    expect(lee(sps(framesOnly: true, tick: 1, escala: 60)).fps, 30);
    expect(lee(sps(framesOnly: true, tick: 1, escala: 50)).fps, 25);
    expect(lee(sps(framesOnly: true, tick: 1001, escala: 120000)).fps,
        closeTo(59.94, 0.001));
    expect(lee(sps(framesOnly: false, tick: 1, escala: 50)).fps, 25);
    expect(lee(sps(framesOnly: true, tick: 0, escala: 60)).fps, isNull);
    // Cortada a mitad de la cadencia: lo demás sigue valiendo.
    final entera = sps(framesOnly: true, tick: 1001, escala: 60000);
    final cortada = lee(entera.sublist(0, entera.length - 6));
    expect(cortada.fps, isNull);
    expect(cortada.height, 1088);
  });

  test('el veredicto trae la cadencia si la cabecera la declara', () {
    final visto = mira(junta([
      tablas(),
      imagen(sps(framesOnly: true, tick: 1001, escala: 60000)),
      imagen(null),
    ]));
    expect(visto.single.$1, isFalse);
    expect(visto.single.$2,
        {'alto': 1088, 'mbaff': 0, 'fps': 29.97, 'primero': 1});
  });

  test('la cabecera sintética dice lo que se le pide', () {
    final campo =
        H264Sps.parse(Uint8List.fromList(sps(framesOnly: false)))!;
    expect(campo.framesOnly, isFalse);
    expect(campo.mbaff, isFalse);
    expect((campo.width, campo.height), (1920, 1088));
    final cuadro = H264Sps.parse(Uint8List.fromList(sps(framesOnly: true)))!;
    expect(cuadro.framesOnly, isTrue);
    expect((cuadro.width, cuadro.height), (1920, 1088));
    expect(
        H264Sps.parse(
                Uint8List.fromList(sps(framesOnly: false, mbaff: true)))!
            .mbaff,
        isTrue);
  });

  test('una cabecera cortada o absurda no es un veredicto', () {
    final entera = sps(framesOnly: false);
    for (var n = 0; n < entera.length - 2; n++) {
      expect(H264Sps.parse(Uint8List.fromList(entera.sublist(0, n))), isNull,
          reason: '$n bytes');
    }
    expect(H264Sps.parse(Uint8List(40)..fillRange(0, 40, 0xff)), isNull);
  });

  test('entrelazado: un veredicto, con la primera imagen', () {
    final v = mira(junta([tablas(), imagen(sps(framesOnly: false))]));
    expect(v, hasLength(1));
    expect(v.single.$1, isTrue);
    expect(v.single.$2, {'alto': 1088, 'mbaff': 0, 'primero': 1});
  });

  test('progresivo: veredicto «no»', () {
    final v = mira(junta([tablas(), imagen(sps(framesOnly: true))]));
    expect(v.single.$1, isFalse);
    expect(v.single.$2['primero'], 1);
  });

  test('da igual cómo lleguen troceados los bytes, y con basura delante', () {
    final flujo = junta([
      Uint8List.fromList([1, 2, 3, 0x47, 5]),
      tablas(),
      imagen(null),
      imagen(sps(framesOnly: false)),
      imagen(null),
      imagen(sps(framesOnly: false)),
    ]);
    for (final step in [400, 563, 1000, 188 * 7, 65536]) {
      final v = mira(flujo, step: step);
      expect(v.map((e) => e.$1), [true], reason: 'tramos de $step');
    }
  });

  test('un cambio pide dos cabeceras seguidas; una suelta no cambia nada', () {
    final si = imagen(sps(framesOnly: false));
    final no = imagen(sps(framesOnly: true));
    expect(mira(junta([tablas(), si, no, si, si, no])).map((e) => e.$1),
        [true]);
    final v = mira(junta([tablas(), si, si, no, no, no, si, si]));
    expect(v.map((e) => e.$1), [true, false, true]);
    expect(v.map((e) => e.$2['primero']), [1, 0, 0]);
  });

  test('otro códec de vídeo: «no», una vez, sin mirar las imágenes', () {
    final v = mira(junta(
        [tablas(type: 0x24), imagen(sps(framesOnly: false)), tablas(type: 0x24)]));
    expect(v.single.$1, isFalse);
    expect(v.single.$2['codec'], 'otro');
  });

  test('sin tablas, cifrado o con errores de transporte: nada', () {
    expect(mira(imagen(sps(framesOnly: false))), isEmpty);
    final cifrado = imagen(sps(framesOnly: false));
    for (var at = 0; at < cifrado.length; at += 188) {
      cifrado[at + 3] |= 0x80;
    }
    expect(mira(junta([tablas(), cifrado])), isEmpty);
    final roto = imagen(sps(framesOnly: false));
    for (var at = 0; at < roto.length; at += 188) {
      roto[at + 1] |= 0x80;
    }
    expect(mira(junta([tablas(), roto])), isEmpty);
  });

  test('bytes cualesquiera no lo rompen', () {
    final ruido = Uint8List(188 * 400);
    var x = 12345;
    for (var i = 0; i < ruido.length; i++) {
      x = (x * 1103515245 + 12345) & 0x7fffffff;
      ruido[i] = i % 188 == 0 ? 0x47 : x >> 16;
    }
    // Todos los PID valen como tabla o como vídeo.
    for (var at = 0; at < ruido.length; at += 188) {
      ruido[at + 1] = at % 376 == 0 ? 0x40 : 0x41;
      ruido[at + 2] = 0;
    }
    expect(() => mira(junta([tablas(), ruido])), returnsNormally);
  });

  group('con flujos de verdad', () {
    test('el de campos entrelazados de las pruebas (x264, MBAFF)', () {
      final v = mira(File('test/fixtures/directo_entrelazado.ts').readAsBytesSync());
      expect(v.single.$1, isTrue);
      // 12,5 imágenes/s: lo mismo que dice mpv de ese archivo.
      expect(v.single.$2, {'alto': 288, 'mbaff': 1, 'fps': 12.5, 'primero': 1});
    });

    test('los progresivos de las pruebas', () {
      for (final f in ['directo_16s.ts', 'directo_dos_pistas.ts']) {
        final v = mira(File('test/fixtures/$f').readAsBytesSync());
        expect(v.map((e) => e.$1), [false], reason: f);
      }
      // Y su cadencia: 5 imágenes/s, lo mismo que dice mpv.
      final v = mira(File('test/fixtures/directo_16s.ts').readAsBytesSync());
      expect(v.single.$2['fps'], 5);
    });

    // Muestras grandes (1080i de campos sueltos, HEVC…): fuera del repositorio.
    final folder = Platform.environment['RENSI_MUESTRAS'];
    test('muestras externas', () {
      for (final (name, expected) in [
        ('1080i-uniforme.ts', true),
        ('1080i-marca-mezclada.ts', true),
        ('campos-sueltos.ts', true),
        ('1080p.ts', false),
        ('1080p-hevc.ts', false),
      ]) {
        final file = File('$folder/$name');
        if (!file.existsSync()) continue;
        final v = mira(file.readAsBytesSync(), step: 7000);
        expect(v.map((e) => e.$1), [expected], reason: name);
      }
    }, skip: folder == null ? 'sin RENSI_MUESTRAS' : false);
  });
}
