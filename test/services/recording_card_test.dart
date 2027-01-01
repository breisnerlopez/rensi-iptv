// La ficha de una grabación: qué guarda, qué no, y qué pasa con una ajena.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';

void main() {
  late Directory dir;
  late String ts;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ficha');
    ts = '${dir.path}/Canal-20270101-210000.ts';
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('se guarda junto al archivo y se lee igual', () {
    const card = RecordingCard(channel: 'La 1 HD', program: 'Telediario');
    expect(card.write(ts), isTrue);
    expect(File('$ts.json').existsSync(), isTrue);
    expect(File('$ts.json.tmp').existsSync(), isFalse);
    var read = RecordingCard.read(ts)!;
    expect(read.channel, 'La 1 HD');
    expect(read.program, 'Telediario');
    expect(read.end, isNull, reason: 'aún grabando');
    expect(read.watched, Duration.zero);
    expect(read.seen, isFalse);

    read
        .copyWith(
            end: RecordingEnd.limit,
            watched: const Duration(minutes: 12),
            title: 'El partido')
        .write(ts);
    read = RecordingCard.read(ts)!;
    expect(read.end, RecordingEnd.limit);
    expect(read.watched, const Duration(minutes: 12));
    expect(read.title, 'El partido');
    expect(read.channel, 'La 1 HD', reason: 'lo demás no se pierde');

    RecordingCard.delete(ts);
    expect(dir.listSync(), isEmpty);
    expect(RecordingCard.read(ts), isNull);
  });

  test('solo lleva lo que se ve: ni direcciones ni claves', () {
    const RecordingCard(channel: 'Canal', program: 'Programa').write(ts);
    final json = jsonDecode(File('$ts.json').readAsStringSync()) as Map;
    expect(json.keys.toSet(), {'v', 'channel', 'program'});
  });

  test('una ficha ajena o rota no rompe nada ni mete textos enormes', () {
    final f = File('$ts.json');
    f.writeAsStringSync('no es json');
    expect(RecordingCard.read(ts), isNull);
    f.writeAsStringSync('[1, 2]');
    expect(RecordingCard.read(ts), isNull);
    f.writeAsStringSync(jsonEncode({
      'channel': 'A' * 500,
      'program': 'uno\ndos\u0000tres',
      'end': 'inventado',
      'watched_ms': -5,
      'seen': 'sí',
      'title': 7,
    }));
    final card = RecordingCard.read(ts)!;
    expect(card.channel.length, 120);
    expect(card.program, 'uno dos tres');
    expect(card.end, isNull);
    expect(card.watched, Duration.zero);
    expect(card.seen, isFalse);
    expect(card.title, '');
    // Demasiado grande para ser nuestra: ni se lee.
    f.writeAsStringSync(jsonEncode({'channel': 'x', 'relleno': 'y' * 20000}));
    expect(RecordingCard.read(ts), isNull);
  });

  test('cada motivo de fin tiene nombre propio y se reconoce', () {
    for (final end in RecordingEnd.values) {
      expect(RecordingEnd.parse(end.name), end);
    }
    expect(RecordingEnd.parse(null), isNull);
  });
}
