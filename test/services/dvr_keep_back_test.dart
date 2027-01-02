// «Grabar desde hace N min»: el ajuste (apagado de fábrica) le dice al relevo
// cuánto de lo ya visto guardar; al grabar se puede empezar por ahí; y lo que
// le falte a la grabación queda apuntado en su ficha y se avisa.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr/recording_gate.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';
import 'package:shared_preferences/shared_preferences.dart';

const gb = 1024 * 1024 * 1024;
const url = 'http://proveedor.example/live/u/p/7.ts';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dvr = DvrService.instance;
  late Directory dir;
  late Player player;
  final asked = <(Duration, String, int, int)>[];
  final notices = <String>[];
  var kept = Duration.zero;
  int? free;
  var last = '';

  setUpAll(MediaKit.ensureInitialized);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('ya_visto');
    player = Player();
    asked.clear();
    notices.clear();
    kept = Duration.zero;
    free = 20 * gb;
    DvrService.canMuxOverride = false; // como el libmpv de Android
    RecordingGate.debugOverride = true;
    dvr.debugForgetKeepBack();
    dvr
      ..internalDirectory = (() async => dir)
      ..keepBackDirectory = (() async => Directory('${dir.path}/cache'))
      ..freeSpace = ((_) async => free)
      ..onNotice = notices.add
      ..relayKeepBack =
          (w, {required directory, required maxBytes, required reserveBytes}) {
            asked.add((w, directory, maxBytes, reserveBytes));
          }
      ..relayKept = ((_) async => kept)
      ..relayStart = (u, path, reserve) async {
        File(last = path).writeAsBytesSync(const []);
        return true;
      }
      ..relayStop = (u) async {
        File(last).writeAsBytesSync(List.filled(188 * 10, 0x47));
        return 1880;
      };
  });
  tearDown(() async {
    if (dvr.isRecording) await dvr.stop(player);
    DvrService.canMuxOverride = null;
    RecordingGate.debugOverride = null;
    dvr.debugForgetKeepBack();
    dvr
      ..internalDirectory = null
      ..keepBackDirectory = null
      ..onNotice = null;
    await player.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('de fábrica está apagado: al relevo no se le pide nada, no se crea '
      'carpeta y no hay «desde hace»', () async {
    await dvr.applyKeepBack();
    expect(asked, isEmpty);
    expect(dvr.keepsBack, isFalse);
    kept = const Duration(minutes: 9);
    expect(await dvr.keptBack(url), Duration.zero);
    expect(Directory('${dir.path}/cache').existsSync(), isFalse);
  });

  test('encendido a 15 min: se le pide al relevo una vez, en la caché de la '
      'app, con tope de tamaño y el margen de la memoria interna', () async {
    SharedPreferences.setMockInitialValues({'rec_back_minutes': 15});
    await dvr.applyKeepBack();
    await dvr.applyKeepBack();
    expect(asked, hasLength(1));
    final (window, where, max, reserve) = asked.single;
    expect(window, const Duration(minutes: 15));
    expect(where, '${dir.path}/cache/visto');
    expect(where, isNot(startsWith('${dir.path}/recordings')));
    expect(max, 15 * kLiveShiftTypicalBytesPerMinute * 3);
    expect(reserve, dvrReserveFor(internal: true));
    expect(dvr.keepsBack, isTrue);
    kept = const Duration(minutes: 4);
    expect(await dvr.keptBack(url), const Duration(minutes: 4));
    expect(
      await dvr.keptBack(null),
      Duration.zero,
      reason: 'un canal que no va por el relevo',
    );
  });

  test(
    'al apagarlo en Ajustes se le dice al relevo, y deja de ofrecerse',
    () async {
      SharedPreferences.setMockInitialValues({'rec_back_minutes': 5});
      await dvr.applyKeepBack();
      SharedPreferences.setMockInitialValues({'rec_back_minutes': 0});
      await dvr.applyKeepBack();
      expect(asked.map((a) => a.$1), [
        const Duration(minutes: 5),
        Duration.zero,
      ]);
      expect(dvr.keepsBack, isFalse);
      kept = const Duration(minutes: 4);
      expect(await dvr.keptBack(url), Duration.zero);
    },
  );

  test('el relevo deja de guardarlo (`anillo`): toca decirlo una vez, no en '
      'cada canal; tras cambiar el ajuste, otra vez; apagado, nunca', () async {
    expect(
      dvr.ringWentOff(),
      isFalse,
      reason: 'no se guardaba: nada que decir',
    );
    SharedPreferences.setMockInitialValues({'rec_back_minutes': 5});
    await dvr.applyKeepBack();
    expect(dvr.ringWentOff(), isTrue);
    expect(dvr.ringWentOff(), isFalse);
    SharedPreferences.setMockInitialValues({'rec_back_minutes': 15});
    await dvr.applyKeepBack();
    expect(dvr.ringWentOff(), isTrue);
  });

  test('un valor que no es de la lista cuenta como apagado', () async {
    SharedPreferences.setMockInitialValues({'rec_back_minutes': 999});
    await dvr.applyKeepBack();
    expect(asked, isEmpty);
  });

  test('con la compuerta apagada no se guarda nada aunque el ajuste esté '
      'puesto', () async {
    RecordingGate.debugOverride = false;
    SharedPreferences.setMockInitialValues({'rec_back_minutes': 30});
    await dvr.applyKeepBack();
    expect(asked, isEmpty);
    expect(dvr.keepsBack, isFalse);
  });

  test('si graba el propio motor (ya tiene su retroceso) tampoco', () async {
    DvrService.canMuxOverride = true;
    SharedPreferences.setMockInitialValues({'rec_back_minutes': 30});
    await dvr.applyKeepBack();
    expect(asked, isEmpty);
  });

  test('si el relevo no contesta cuánto hay, es que no hay', () async {
    SharedPreferences.setMockInitialValues({'rec_back_minutes': 5});
    await dvr.applyKeepBack();
    dvr.relayKept = (_) async => throw StateError('cerrado');
    expect(await dvr.keptBack(url), Duration.zero);
  });

  test('grabar desde hace 3 min: la grabación empieza 3 min antes (su hora y '
      'su ficha) y lo ya visto cuenta para el sitio', () async {
    final before = DateTime.now();
    expect(
      await dvr.record(
        player,
        channelName: 'Canal',
        relayUrl: url,
        backlog: const Duration(minutes: 3),
      ),
      isNull,
    );
    final since = dvr.since.value!;
    final back = before.difference(since);
    expect(back.inSeconds, inInclusiveRange(178, 185));
    expect(dvr.debugPendingBacklog, const Duration(minutes: 3));
    await dvr.stop(player);

    // La siguiente, desde ahora: no hereda lo pedido antes.
    expect(
      await dvr.record(player, channelName: 'Canal', relayUrl: url),
      isNull,
    );
    expect(dvr.debugPendingBacklog, Duration.zero);
    await dvr.stop(player);

    // Sin sitio para lo ya visto más el margen: no se empieza.
    free = dvrReserveFor(internal: true) + kLiveShiftTypicalBytesPerMinute;
    expect(
      await dvr.record(
        player,
        channelName: 'Canal',
        relayUrl: url,
        backlog: const Duration(minutes: 3),
      ),
      DvrProblem.noSpace,
    );
    expect(
      await dvr.record(player, channelName: 'Canal', relayUrl: url),
      isNull,
      reason: 'desde ahora sí cabe',
    );
  });

  test('a la grabación le falta un trozo de lo ya visto (`salto`): queda en '
      'su ficha y se avisa UNA vez', () async {
    expect(
      await dvr.record(player, channelName: 'Canal', relayUrl: url),
      isNull,
    );
    final path = dvr.activePath!;
    dvr.relayEvent('grabación aviso', {'url': url, 'motivo': 'salto'});
    dvr.relayEvent('grabación aviso', {'url': url, 'motivo': 'salto'});
    expect(notices, ['salto']);
    expect(RecordingCard.read(path)!.gap, isTrue);
    expect(RecordingCard.read(path)!.partial, isFalse);
    await dvr.stop(player);
    final card = RecordingCard.read(path)!;
    expect(card.gap, isTrue, reason: 'cerrarla no lo borra');
    expect(card.end, RecordingEnd.stopped);
  });

  test('no dio tiempo a copiar todo (`copia_incompleta`): lo mismo', () async {
    expect(
      await dvr.record(player, channelName: 'Canal', relayUrl: url),
      isNull,
    );
    final path = dvr.activePath!;
    dvr.relayEvent('grabación aviso', {
      'url': url,
      'motivo': 'copia_incompleta',
    });
    expect(notices, ['copia_incompleta']);
    expect(RecordingCard.read(path)!.partial, isTrue);
  });

  test('el aviso de OTRO canal, o sin grabación, no toca nada', () async {
    dvr.relayEvent('grabación aviso', {'url': url, 'motivo': 'salto'});
    expect(
      await dvr.record(player, channelName: 'Canal', relayUrl: url),
      isNull,
    );
    dvr.relayEvent('grabación aviso', {
      'url': 'http://proveedor.example/live/u/p/8.ts',
      'motivo': 'salto',
    });
    expect(notices, isEmpty);
    expect(RecordingCard.read(dvr.activePath!)!.gap, isFalse);
  });

  test(
    'la ficha guarda y lee las dos marcas; una ficha antigua no las tiene',
    () {
      final f = '${dir.path}/x.ts';
      File(f).writeAsBytesSync(const [0x47]);
      const RecordingCard(channel: 'C', gap: true, partial: true).write(f);
      final read = RecordingCard.read(f)!;
      expect((read.gap, read.partial), (true, true));
      const RecordingCard(channel: 'C').write(f);
      final old = RecordingCard.read(f)!;
      expect((old.gap, old.partial), (false, false));
      expect(
        RecordingCard.fileFor(f).readAsStringSync(),
        isNot(contains('gap')),
      );
    },
  );
}
