import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/epg/xz_decoder.dart';
import 'package:rensi_iptv/services/xmltv_parser.dart';

typedef _P = (String, int, int, String, String, String);

(List<XmltvChannel>, List<_P>, XmltvStreamParser) _parse(List<int> bytes,
    {int chunk = 1 << 20, String? language}) {
  final channels = <XmltvChannel>[];
  final out = <_P>[];
  final p = XmltvStreamParser(
    language: language,
    onChannel: channels.add,
    onProgramme: (c, a, b, t, s, d) =>
        out.add((c, a, b, t.toString(), s.toString(), d.toString())),
  );
  for (var i = 0; i < bytes.length; i += chunk) {
    p.add(bytes.sublist(i, min(i + chunk, bytes.length)));
  }
  p.close();
  return (channels, out, p);
}

int _s(int y, int mo, int d, int h, [int mi = 0]) =>
    DateTime.utc(y, mo, d, h, mi).millisecondsSinceEpoch ~/ 1000;

const _tricky = '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE tv [ <!ELEMENT tv (channel*)> <!ENTITY x "y"> ]>
<!-- <programme start="20260101000000" channel="no"><title>No</title></programme> -->
<tv>
  <channel id="uno.es">
    <display-name>Uno &amp; Medio</display-name>
    <display-name lang="en">One</display-name>
    <icon src="http://x/1.png?a=1&amp;b=2"/>
  </channel>
  <programme channel='uno.es' start='20260815120000 +0200' stop='20260815130000 +0200'>
    <title lang="en">News</title>
    <title lang="es">Telediario &#x201C;mañana&#x201D;</title>
    <sub-title>Edición &lt;1&gt;</sub-title>
    <desc><![CDATA[Con </programme> y <b>negrita</b> & más]]></desc>
    <credits><actor role="a > b">Nadie</actor></credits>
    <category lang="es">Noticias</category>
  </programme>
  <programme start="202608151300" channel="uno.es"><title>Sin final</title></programme>
  <programme start="20260815140000 +05:30" stop="20260815150000 +05:30" channel="uno.es">
    <title>A&B y 日本語 😀</title></programme>
</tv>
''';

void main() {
  test('textos, entidades, CDATA, comentarios y atributos raros', () {
    final (channels, p, parser) = _parse(utf8.encode(_tricky), language: 'es');
    expect(channels.single.id, 'uno.es');
    expect(channels.single.names, ['Uno & Medio', 'One']);
    expect(channels.single.icon, 'http://x/1.png?a=1&b=2');
    expect(p, hasLength(3));
    expect(p[0].$2, _s(2026, 8, 15, 10));
    expect(p[0].$4, 'Telediario “mañana”', reason: 'el título en español');
    expect(p[0].$5, 'Edición <1>');
    expect(p[0].$6, 'Con </programme> y <b>negrita</b> & más');
    expect(p[1].$3, 0, reason: 'sin final: lo pone la ingesta');
    expect(p[2].$2, _s(2026, 8, 15, 8, 30));
    expect(p[2].$4, 'A&B y 日本語 😀');
    expect(parser.isComplete, isTrue);
  });

  test('sin idioma preferido se queda el primero', () {
    final (_, p, _) = _parse(utf8.encode(_tricky));
    expect(p[0].$4, 'News');
  });

  test('el resultado no depende de por dónde se corte la descarga', () {
    final bytes = utf8.encode(_tricky);
    final (_, whole, _) = _parse(bytes, language: 'es');
    for (final chunk in [1, 2, 3, 7, 13, 64, 257]) {
      final (c, p, _) = _parse(bytes, chunk: chunk, language: 'es');
      expect(p, whole, reason: 'trozos de $chunk');
      expect(c.single.names, ['Uno & Medio', 'One']);
    }
  });

  test('ISO-8859-1, Windows-1252 y UTF-16', () {
    const body = '<tv><programme start="20260815120000" stop="20260815130000" '
        'channel="ñ"><title>Mañana</title></programme></tv>';
    final latin = latin1
        .encode('<?xml version="1.0" encoding="ISO-8859-1"?>$body');
    final (_, a, _) = _parse(latin, chunk: 5);
    expect((a.single.$1, a.single.$4), ('ñ', 'Mañana'));

    final cp = [
      ...latin1.encode('<?xml version="1.0" encoding="windows-1252"?>'
          '<tv><programme start="20260815120000" stop="20260815130000" '
          'channel="c"><title>'),
      0x93, 0x80, 0x94, //
      ...latin1.encode('</title></programme></tv>'),
    ];
    expect(_parse(cp).$2.single.$4, '“€”');

    final units = '\uFEFF<?xml version="1.0" encoding="UTF-16"?>$body'
        .replaceFirst('Mañana', 'Mañana 😀')
        .codeUnits;
    final le = [for (final u in units) ...[u & 0xFF, u >> 8]];
    expect(_parse(le, chunk: 3).$2.single.$4, 'Mañana 😀');
  });

  test('cambio de hora: el instante manda, no la hora escrita', () {
    // 25-10-2026, España: de las 02:00 +0200 a las 02:30 +0100 hay 1 h 30 min.
    final (_, p, _) = _parse(utf8.encode(
        '<tv><programme start="20261025020000 +0200" '
        'stop="20261025023000 +0100" channel="c"><title>x</title>'
        '</programme></tv>'));
    expect(p.single.$3 - p.single.$2, 90 * 60);
    expect(p.single.$2, _s(2026, 10, 25, 0));
  });

  test('basura: no se cuelga ni se inventa programas', () {
    expect(_parse(utf8.encode('<html><body>403</body></html>')).$3.isXmltv,
        isFalse);
    expect(_parse(const []).$2, isEmpty);
    final cut = utf8.encode(_tricky).sublist(0, 900);
    final (_, p, parser) = _parse(cut);
    expect(p.length, lessThan(3));
    expect(parser.isComplete, isFalse);
    final endless = Uint8List(5 * 1024 * 1024)..fillRange(0, 5 << 20, 0x61);
    endless[0] = 0x3C;
    expect(() => _parse(endless), throwsFormatException);
  });

  group('xz', () {
    Uint8List unpack(List<int> data, int chunk) {
      final out = BytesBuilder();
      final d = XzDecoder((b) => out.add(b));
      for (var i = 0; i < data.length; i += chunk) {
        d.add(data.sublist(i, min(i + chunk, data.length)));
      }
      d.close();
      return out.takeBytes();
    }

    // printf 'Rensi Rensi Rensi guia\n' | xz -9e | base64
    const fixture = '/Td6WFoAAATm1rRGBMAZFyEBHAAAAAAAAAAAAIvG7sLgABYAEV0AKRlJx2a0NE9ZJdpvBN4L9gAAAAAASBGS7ST1yAIAATUXWvJkAR+2830BAAAAAARZWg==';

    test('un archivo pequeño, a cualquier trozo', () {
      final data = base64.decode(fixture);
      for (final chunk in [1, 5, 1000]) {
        expect(utf8.decode(unpack(data, chunk)), 'Rensi Rensi Rensi guia\n');
      }
      expect(() => unpack(data.sublist(0, data.length - 20), 100),
          throwsFormatException);
      expect(() => unpack(utf8.encode('esto no es un xz, seguro'), 100),
          throwsFormatException);
    });

    test('contra la herramienta xz: varios preajustes, bloques y flujos', () {
      final dir = Directory.systemTemp.createTempSync('xz');
      addTearDown(() => dir.deleteSync(recursive: true));
      final random = Random(7);
      final b = BytesBuilder();
      while (b.length < 3 << 20) {
        b.add(utf8.encode('<programme start="${random.nextInt(1 << 30)}">'));
        if (random.nextInt(50) == 0) {
          // Tramos incompresibles: obligan a LZMA2 a copiar sin comprimir.
          b.add([for (var i = 0; i < 70000; i++) random.nextInt(256)]);
        }
      }
      final data = b.takeBytes();
      final f = File('${dir.path}/a')..writeAsBytesSync(data);
      for (final args in [
        ['-1'],
        ['-6', '-C', 'crc32'],
        ['-0', '--block-size=300000', '-C', 'sha256'],
        ['--lzma2=dict=64KiB,lc=1,lp=2,pb=0', '-C', 'none'],
      ]) {
        final r = Process.runSync('xz', ['-k', '-c', ...args, f.path],
            stdoutEncoding: null);
        final packed = r.stdout as List<int>;
        expect(unpack(packed, 10007), data, reason: '$args');
        expect(unpack([...packed, 0, 0, 0, 0, ...packed], 65536).length,
            data.length * 2,
            reason: 'dos flujos seguidos');
      }
    }, skip: !File('/usr/bin/xz').existsSync() ? 'sin xz' : false);
  });
}
