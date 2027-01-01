// La marca de entrelazado de punta a punta: la libmpv de Rensi compilada para Linux
// abre un canal con la marca mezclada y aquí se lee lo que cuenta su filtro, igual
// que lo lee la app. No necesita TV. El filtro en sí (bytes y píxeles) lo prueba
// tool/motor/prueba_campos.sh.
//
//   tool/motor/compilar.sh host && tool/motor/muestra_entrelazado.py <muestras>
//   RENSI_LIBMPV=<…>/salida/host/libmpv.so RENSI_MUESTRAS=<muestras> \
//     flutter test <este archivo>
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/playback/interlaced_marks.dart';

final _libmpv = Platform.environment['RENSI_LIBMPV'] ?? '';
final _samples = Platform.environment['RENSI_MUESTRAS'] ?? '';

void main() {
  final skip = _libmpv.isEmpty || _samples.isEmpty
      ? 'faltan RENSI_LIBMPV o RENSI_MUESTRAS'
      : null;

  setUpAll(() {
    if (skip != null) return;
    TestWidgetsFlutterBinding.ensureInitialized();
    MediaKit.ensureInitialized(libmpv: _libmpv);
  });

  /// Reproduce [file] entero con [mode] y devuelve los avisos del filtro.
  Future<List<InterlacedReport>> play(String file, InterlacedMarks mode) async {
    final player = Player(
        configuration: const PlayerConfiguration(logLevel: MPVLogLevel.warn));
    final seen = <InterlacedReport>[];
    final sub = player.stream.log.listen((l) {
      final r = InterlacedReport.parse(l.text);
      if (r != null) seen.add(r);
    });
    final mpv = player.platform! as NativePlayer;
    for (final (k, v) in [
      ('vo', 'null'),
      ('ao', 'null'),
      ('vid', 'auto'), // media_kit lo deja en «no» sin controlador de vídeo
      ('hwdec', 'no'),
      ('untimed', 'yes'),
      ('vd-lavc-bsf', mode.option),
    ]) {
      await mpv.command(['set', k, v]);
    }
    expect(await mpv.getProperty('vd-lavc-bsf'), mode.option);
    final done = player.stream.completed.firstWhere((c) => c);
    await player.open(Media('$_samples/$file'));
    await done.timeout(const Duration(seconds: 60));
    await player.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await sub.cancel();
    return seen;
  }

  test('mira: cuenta los cambios de la marca y no toca nada', () async {
    final seen = await play('1080i-marca-mezclada.ts', InterlacedMarks.mira);
    expect(seen.first.when, 'inicio');
    expect(seen.where((r) => r.when == 'cambio'), isNotEmpty);
    final last = seen.last;
    expect(last.interlaced, isTrue);
    expect(last.progressive, 15);
    expect(last.changes, greaterThanOrEqualTo(8));
    expect(last.changesCoded, 0);
    // La muestra es toda MBAFF y todos sus fotogramas llevan SEI.
    expect([last.fields, last.mbaff, last.frames], [0, last.pictures, 0]);
    expect(last.structureChanges, 0);
    expect(last.withoutTiming, 0);
    expect(last.rewritten, 0);
    expect(last.errors, 0);
    expect(last.mode, InterlacedMarks.mira);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));

  test('marca: arregla justo los fotogramas que venían como progresivos',
      () async {
    final seen = await play('1080i-marca-mezclada.ts', InterlacedMarks.marca);
    expect(seen.last.rewritten, 15);
    expect(seen.last.errors, 0);
    expect(seen.last.mode, InterlacedMarks.marca);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));

  test('quita: a todos los fotogramas', () async {
    final seen = await play('1080i-marca-mezclada.ts', InterlacedMarks.quita);
    expect(seen.last.rewritten, seen.last.pictures);
    expect(seen.last.errors, 0);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));

  test('un canal progresivo no se toca, con ningún modo', () async {
    for (final mode in [InterlacedMarks.marca, InterlacedMarks.quita]) {
      final seen = await play('1080p.ts', mode);
      expect(seen.last.interlaced, isFalse, reason: mode.name);
      expect(seen.last.changes, 0, reason: mode.name);
      expect(seen.last.rewritten, 0, reason: mode.name);
    }
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));

  // `campos-sueltos.ts`: CVPA1_TOSHIBA_B de conformidad, en TS (prueba_campos.sh).
  final paff = File('$_samples/campos-sueltos.ts').existsSync()
      ? skip
      : 'falta campos-sueltos.ts';

  test('junta: de los campos sueltos sale un paquete por fotograma', () async {
    final seen = await play('campos-sueltos.ts', InterlacedMarks.junta);
    final last = seen.last;
    expect(last.fields, greaterThan(0));
    expect(last.joined, last.fields ~/ 2);
    expect(last.orphans, 0);
    expect(last.packetsOut, last.packetsIn - last.joined);
    expect(last.errors, 0);
    final plain = await play('campos-sueltos.ts', InterlacedMarks.mira);
    expect(plain.last.packetsOut, plain.last.packetsIn);
    expect(plain.last.joined, 0);
  }, skip: paff, timeout: const Timeout(Duration(minutes: 2)));

  test('HEVC y apagado: sin filtro, se reproduce igual', () async {
    expect(await play('1080p-hevc.ts', InterlacedMarks.marca), isEmpty);
    expect(await play('1080i-marca-mezclada.ts', InterlacedMarks.off), isEmpty);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));
}
