// El almacén: en qué volumen se guarda el retroceso (USB o memoria de la
// app), con qué tope, y cómo se acota el archivo donde no hay «huecos».
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations_es.dart';
import 'package:rensi_iptv/playback/live_buffer.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';
import 'package:rensi_iptv/playback/timeshift/live_store.dart';
import 'package:rensi_iptv/qa/qa_commands.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'live_shift_session_test.dart' show FakeEngine, gb, mb;

/// Un motor cuyo archivo puede dejar de crecer (la escritura falla) o que
/// deja de contestar (parado escribiendo).
class UsbEngine extends FakeEngine {
  bool writeFails = false;
  bool hung = false;

  @override
  void advance(int seconds) {
    final before = fileBytes;
    super.advance(seconds);
    if (writeFails) fileBytes = before;
  }

  @override
  Future<String> option(String name) async {
    if (hung) await Completer<void>().future;
    return super.option(name);
  }
}

void main() {
  setUp(() => LiveBuffer.cacheOptions(seconds: 15));

  late Directory internal;
  late Directory usbDir;
  late UsbEngine engine;
  late DateTime now;
  final notices = <LiveShiftNotice>[];
  late Map<String, int?> free;
  // Los reintentos de la sonda que quedan para luego, con su espera.
  final retries = <(Duration, Future<void> Function())>[];

  /// Pasa el rato y se hace el siguiente reintento pendiente.
  Future<void> retry() async {
    final (after, run) = retries.removeAt(0);
    now = now.add(after);
    await run();
  }

  StoreVolume usb([String id = '1A2B-3C4D']) => StoreVolume(
        id: id,
        label: 'Pendrive',
        cachePath: '${usbDir.path}/$id/cache',
        filesPath: '${usbDir.path}/$id/files',
      );

  Future<int?> freeOf(String path) async {
    for (final e in free.entries) {
      if (path.contains(e.key)) return e.value;
    }
    return 20 * gb;
  }

  setUp(() {
    internal = Directory.systemTemp.createTempSync('almacen_interna');
    usbDir = Directory.systemTemp.createTempSync('almacen_usb');
    engine = UsbEngine();
    now = DateTime(2027, 1, 1, 21);
    notices.clear();
    free = {};
    LiveStore.debugReset();
    LiveShiftSession.directoryOverride = () async => internal;
    LiveShiftSession.fileLimitFloor = gb;
    liveShiftLimit.value = null;
    // FAT32 mientras no se diga otra cosa: sin trozos y 4 GB por archivo.
    LiveStore.limitProbeOverride = (_) async => true;
    LiveStore.speedOverride = (_) async => 20.0 * mb;
    LiveStore.clock = () => now;
    retries.clear();
    LiveStore.retryOverride = (after, run) => retries.add((after, run));
  });
  /// Tras un `debugReset` a mitad de prueba: el reloj y los reintentos.
  void hooks() {
    LiveStore.clock = () => now;
    retries.clear();
    LiveStore.retryOverride = (after, run) => retries.add((after, run));
  }

  tearDown(() {
    LiveShiftSession.directoryOverride = null;
    LiveShiftSession.fileLimitFloor = gb;
    LiveStore.debugReset();
    for (final d in [internal, usbDir]) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
  });

  Future<LiveShiftSession?> open({
    StorePref pref = StorePref.auto,
    bool holes = false,
    int minutes = 15,
  }) =>
      LiveShiftSession.open(
        engine: engine,
        minutes: minutes,
        pref: pref,
        freeSpace: freeOf,
        // La memoria de la app devuelve trozos; el USB, según el caso.
        canPunch: (root) async =>
            root.path.startsWith(internal.path) ? true : holes,
        onNotice: notices.add,
      );

  Future<void> live(LiveShiftSession s, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      engine.advance(1);
      now = now.add(const Duration(seconds: 1));
      await s.tick();
    }
  }

  LiveShiftSession onUsb({int budget = 100 * mb, bool holes = false}) {
    final v = usb();
    final dir = Directory('${v.shiftRoot.path}/s1')
      ..createSync(recursive: true);
    return LiveShiftSession(
      engine: engine,
      minutes: 15,
      directory: dir,
      budgetBytes: budget,
      clock: () => now,
      freeSpace: freeOf,
      onNotice: notices.add,
      volume: v,
      holes: holes,
      reserveBytes: LiveStore.usbReserveBytes,
    );
  }

  group('tope', () {
    test('con trozos: como siempre, ventana × caudal y un cuarto de lo libre',
        () {
      expect(liveShiftBudget(minutes: 15, freeBytes: 50 * gb),
          15 * kLiveShiftMaxBytesPerMinute);
      expect(liveShiftBudget(minutes: 15, freeBytes: 4 * gb), gb);
    });

    test('sin trozos y sin máximo por archivo (NTFS, exFAT): un cuarto de lo '
        'libre, nunca más de 16 GB', () {
      expect(
          liveShiftBudget(minutes: 15, freeBytes: 58 * gb, holes: false,
              reserveBytes: LiveStore.usbReserveBytes),
          58 * gb ~/ 4);
      expect(
          liveShiftBudget(minutes: 15, freeBytes: 400 * gb, holes: false),
          kLiveShiftNoHolesMaxBytes);
    });

    test('FAT32: reinicio a 3,5 GB o al 25 % de lo libre, lo menor', () {
      const fat = kFat32MaxFileBytes;
      expect(
          liveShiftBudget(minutes: 15, freeBytes: 58 * gb, holes: false,
              fileLimit: fat, reserveBytes: LiveStore.usbReserveBytes),
          inInclusiveRange(3500 * mb, 3585 * mb));
      expect(
          liveShiftBudget(minutes: 15, freeBytes: 8 * gb, holes: false,
              fileLimit: fat, reserveBytes: LiveStore.usbReserveBytes),
          2 * gb);
    });

    test('FAT32 con 60 min: dos ventanas no caben en un archivo; vale con el '
        'archivo más grande posible', () {
      expect(
          liveShiftBudget(minutes: 60, freeBytes: 58 * gb, holes: false,
              fileLimit: kFat32MaxFileBytes,
              reserveBytes: LiveStore.usbReserveBytes),
          inInclusiveRange(3500 * mb, 3585 * mb));
      expect(
          liveShiftBudget(minutes: 60, freeBytes: 10 * gb, holes: false,
              fileLimit: kFat32MaxFileBytes,
              reserveBytes: LiveStore.usbReserveBytes),
          isNull);
    });

    test('sin trozos y sin sitio para dos ventanas: no merece la pena', () {
      // 15 min de un canal corriente son 675 MB: hacen falta 1350 de tope.
      expect(
          liveShiftBudget(minutes: 15, freeBytes: 5 * gb, holes: false,
              reserveBytes: LiveStore.usbReserveBytes),
          isNull);
      expect(
          liveShiftBudget(minutes: 15, freeBytes: 6 * gb, holes: false,
              reserveBytes: LiveStore.usbReserveBytes),
          6 * gb ~/ 4);
    });

    test('el recortador sin trozos: rota antes viendo el directo', () {
      final t = LiveShiftTrimmer(
          window: const Duration(minutes: 15),
          budgetBytes: 1000,
          holes: false);
      final at = DateTime(2027);
      expect(t.mark(at, 800, behind: Duration.zero), isNull);
      expect(t.rotationDue(atLive: true), isFalse);
      expect(t.mark(at, 910, behind: Duration.zero), isNull,
          reason: 'nunca pide liberar trozos');
      expect(t.rotationDue(atLive: true), isTrue);
      expect(t.rotationDue(atLive: false), isFalse,
          reason: 'por detrás del directo se apura hasta el tope');
      t.mark(at, 1000, behind: Duration.zero);
      expect(t.rotationDue(atLive: false), isTrue);
      // Con trozos nunca toca rotar por esto.
      final h = LiveShiftTrimmer(
          window: const Duration(minutes: 15), budgetBytes: 1000);
      h.mark(at, 5000, behind: Duration.zero);
      expect(h.rotationDue(atLive: true), isFalse);
    });
  });

  group('qué hay montado', () {
    test('el sistema de archivos de verdad está detrás de FUSE', () {
      const mounts = '''
/dev/fuse /storage/emulated fuse rw,lazytime 0 0
/dev/block/vold/public:8,1 /mnt/media_rw/1A2B-3C4D vfat rw,dirsync 0 0
/dev/fuse /mnt/user/0/1A2B-3C4D fuse rw,lazytime 0 0
/dev/fuse /storage/1A2B-3C4D fuse rw,lazytime 0 0
/dev/block/vold/public:8,17 /mnt/media_rw/AAAA-BBBB tntfs rw 0 0
''';
      expect(LiveStore.fsTypeOf('1A2B-3C4D', mounts), 'vfat');
      expect(LiveStore.fsTypeOf('AAAA-BBBB', mounts), 'tntfs');
      expect(LiveStore.fsTypeOf('FFFF-0000', mounts), isNull);
    });

    test('lo que cuenta el lado nativo', () {
      final scan = LiveStore.parseScan({
        'internalAdopted': false,
        'volumes': [
          {
            'uuid': '1A2B-3C4D',
            'label': 'Pendrive',
            'cache': '/storage/1A2B-3C4D/Android/data/app/cache',
            'files': '/storage/1A2B-3C4D/Android/data/app/files',
            'removable': true,
          },
          {'uuid': '', 'cache': '/x'},
          {'uuid': 'SIN-CARPETA'},
        ],
      }, mounts: '/dev/x /mnt/media_rw/1A2B-3C4D vfat rw 0 0');
      expect(scan.usb, hasLength(1));
      expect(scan.usb.single.label, 'Pendrive');
      expect(scan.usb.single.fs, 'vfat');
      expect(scan.usb.single.fatByName, isTrue);
      expect(scan.usb.single.shiftRoot.path,
          '/storage/1A2B-3C4D/Android/data/app/cache/live_shift');
      expect(scan.internalAdopted, isFalse);
      expect(
          LiveStore.parseScan({'internalAdopted': true}).internalAdopted,
          isTrue);
    });

    test('el máximo por archivo se PRUEBA; el nombre solo es una pista',
        () async {
      final dir = Directory('${usbDir.path}/x')..createSync();
      Future<int?> limit(bool? probe, String? fs, {bool holes = false}) {
        LiveStore.debugReset();
        LiveStore.limitProbeOverride = (_) async => probe;
        return LiveStore.probeFileLimit(
            StoreVolume(id: 'V', cachePath: dir.path, fs: fs), dir,
            holes: holes);
      }

      // La prueba manda, diga lo que diga el nombre.
      expect(await limit(true, 'exfat'), kFat32MaxFileBytes);
      expect(await limit(false, 'vfat'), isNull);
      // Si la prueba no contesta: el nombre.
      expect(await limit(null, 'vfat'), kFat32MaxFileBytes);
      expect(await limit(null, 'tntfs'), isNull);
      expect(await limit(null, 'exfat'), isNull);
      // Y si tampoco: sin trozos se supone FAT32 (rotar antes, nunca tarde).
      expect(await limit(null, null), kFat32MaxFileBytes);
      expect(await limit(null, null, holes: true), isNull);
    });

    test('la pregunta de los 4 GB no deja nada y no rompe en este disco',
        () async {
      // El disco de pruebas (ext4, tmpfs…) no es FAT32.
      final dir = Directory('${usbDir.path}/p')..createSync();
      LiveStore.limitProbeOverride = null;
      final limit = await LiveStore.probeFileLimit(
          StoreVolume(id: 'P', cachePath: dir.path), dir,
          holes: true);
      expect(limit, isNull);
      expect(dir.listSync(), isEmpty);
    });
  });

  group('elegir volumen', () {
    test('automático con un USB FAT32 de 58 GB: va al USB, tope 3,5 GB, '
        'sobre lo libre DEL USB', () async {
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      free = {usbDir.path: 58 * gb, internal.path: 2 * gb};
      final s = (await open())!;
      expect(s.inMemory, isFalse);
      expect(s.volume!.id, '1A2B-3C4D');
      expect(s.holes, isFalse);
      expect(s.directory!.path, startsWith(usb().shiftRoot.path));
      expect(s.trimmer.budgetBytes, inInclusiveRange(3500 * mb, 3585 * mb));
      expect(s.reserveBytes, LiveStore.usbReserveBytes);
      expect(internal.listSync(), isEmpty, reason: 'nada en la interna');
      final st = LiveStore.status.value!;
      expect(st.kind, StoreKind.usb);
      expect(st.label, 'Pendrive');
      expect(st.freeBytes, 58 * gb);
      expect(st.holes, isFalse);
      expect(st.why, isNull);
      expect(notices, isEmpty);
      await s.dispose();
    });

    test('USB en NTFS de 58 GB (sin trozos, sin máximo por archivo): tope '
        '25 % de lo libre', () async {
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      LiveStore.limitProbeOverride = (_) async => false;
      free = {usbDir.path: 58 * gb};
      final s = (await open())!;
      expect(s.holes, isFalse);
      expect(s.trimmer.budgetBytes, 58 * gb ~/ 4);
      await s.dispose();
    });

    test('un USB que sí devuelve trozos: tope de ventana', () async {
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      LiveStore.limitProbeOverride = (_) async => false;
      free = {usbDir.path: 58 * gb};
      final s = (await open(holes: true))!;
      expect(s.holes, isTrue);
      expect(s.trimmer.budgetBytes, 15 * kLiveShiftMaxBytesPerMinute);
      await s.dispose();
    });

    test('automático sin USB: la interna, y Ajustes dice por qué', () async {
      final s = (await open())!;
      expect(s.volume, isNull);
      expect(s.directory!.path, startsWith(internal.path));
      expect(LiveStore.status.value!.kind, StoreKind.internal);
      expect(LiveStore.status.value!.why, StoreWhy.noUsb);
      await s.dispose();
    });

    test('«Memoria interna»: aunque haya USB', () async {
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      final s = (await open(pref: StorePref.internal))!;
      expect(s.volume, isNull);
      expect(LiveStore.status.value!.why, isNull);
      expect(usbDir.listSync(), isEmpty, reason: 'ni se toca el USB');
      await s.dispose();
    });

    test('«Memoria interna»: abrir un canal ni pregunta qué hay enchufado; el '
        'USB solo se barre al arrancar', () async {
      var asked = 0;
      LiveStore.scanOverride = () async {
        asked++;
        return StoreScan(usb: [usb()], internalAdopted: true);
      };
      final left = Directory('${usb().shiftRoot.path}/viejo')
        ..createSync(recursive: true);
      for (var i = 0; i < 3; i++) {
        final s = (await open(pref: StorePref.internal))!;
        expect(s.volume, isNull);
        await s.dispose();
      }
      await LiveShiftSession.refresh(minutes: 15, pref: StorePref.internal);
      expect(asked, 0);
      expect(left.existsSync(), isTrue);
      // Al arrancar sí: barre los restos del USB y se entera de lo adoptado.
      await LiveShiftSession.startUp(
          minutes: 15, pref: StorePref.internal, freeSpace: freeOf);
      expect(asked, 1);
      expect(left.existsSync(), isFalse);
      expect(LiveStore.status.value!.adopted, isTrue);
      final s = (await open(pref: StorePref.internal))!;
      expect(asked, 1);
      expect(LiveStore.status.value!.adopted, isTrue,
          reason: 'lo último que se supo');
      await s.dispose();
    });

    test('zapeando: una sola pregunta al sistema por apertura, y ninguna '
        'si se acaba de preguntar', () async {
      var asked = 0;
      var at = DateTime(2027, 1, 1, 21);
      LiveStore.clock = () => at;
      LiveStore.scanOverride = () async {
        asked++;
        return StoreScan(usb: [usb()]);
      };
      free = {usbDir.path: 58 * gb};
      for (var i = 0; i < 4; i++) {
        final s = (await open())!;
        expect(s.volume, isNotNull);
        await s.dispose();
        at = at.add(const Duration(seconds: 2));
      }
      expect(asked, 1);
      at = at.add(LiveStore.scanTtl);
      await (await open())!.dispose();
      expect(asked, 2);
      // Un fallo o entrar en Ajustes hacen preguntar ya.
      LiveStore.forget();
      await (await open())!.dispose();
      expect(asked, 3);
    });

    test('el sistema no contesta: el canal abre igual, a los dos segundos, '
        'con lo último que se supo', () async {
      final never = Completer<StoreScan>();
      LiveStore.scanOverride = () => never.future;
      final clock = Stopwatch()..start();
      final s = (await open())!;
      expect(clock.elapsed, lessThan(const Duration(seconds: 4)));
      expect(s.volume, isNull);
      expect(s.inMemory, isFalse, reason: 'en la memoria de la app');
      await s.dispose();
      // Y el siguiente no vuelve a esperar.
      final again = Stopwatch()..start();
      await (await open())!.dispose();
      expect(again.elapsed, lessThan(const Duration(seconds: 1)));
    });

    test('«Almacenamiento USB» restaurado de una copia en un aparato SIN '
        'USB: guarda en la interna (no se queda en un minuto), Ajustes dice '
        'por qué, y al enchufar uno vuelve al USB', () async {
      SharedPreferences.setMockInitialValues({'store_place': 'usb'});
      final pref = StorePref.parse(await storePlace.read());
      expect(pref, StorePref.usb);
      final s = (await open(pref: pref))!;
      expect(s.inMemory, isFalse);
      expect(s.volume, isNull);
      expect(s.directory!.path, startsWith(internal.path));
      expect(LiveStore.status.value!.kind, StoreKind.internal);
      expect(LiveStore.status.value!.why, StoreWhy.noUsb);
      // Se dice en el reproductor, con un texto cierto: el retroceso está
      // entero, pero no donde se pidió.
      expect(notices, [LiveShiftNotice.usbMissing]);
      notices.clear();
      await s.dispose();
      // Se enchufa: el canal siguiente ya va al USB.
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      free = {usbDir.path: 58 * gb};
      final next = (await open(pref: pref))!;
      expect(next.volume!.id, '1A2B-3C4D');
      expect(LiveStore.status.value!.kind, StoreKind.usb);
      expect(LiveStore.status.value!.why, isNull);
      expect(notices, isEmpty);
      await next.dispose();
    });

    test('Automático sin USB no avisa de nada: nadie pidió el USB', () async {
      final s = (await open())!;
      expect(LiveStore.status.value!.why, StoreWhy.noUsb);
      expect(notices, isEmpty);
      await s.dispose();
    });

    test('«Almacenamiento USB» con el USB conectado pero fallado: en '
        'memoria, y se avisa', () async {
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      LiveStore.markFailed('1A2B-3C4D');
      final s = (await open(pref: StorePref.usb))!;
      expect(s.inMemory, isTrue);
      expect(internal.listSync(), isEmpty);
      expect(LiveStore.status.value!.why, StoreWhy.usbFailed);
      expect(notices, [LiveShiftNotice.storageLost]);
      await s.dispose();
    });

    test('«Almacenamiento USB» con el USB lleno: en memoria, y se avisa',
        () async {
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      free = {usbDir.path: 300 * mb};
      final s = (await open(pref: StorePref.usb))!;
      expect(s.inMemory, isTrue);
      expect(internal.listSync(), isEmpty);
      expect(LiveStore.status.value!.why, StoreWhy.usbSmall);
      expect(notices, [LiveShiftNotice.noSpace]);
      await s.dispose();
    });

    test('USB con poco sitio: automático va a la interna', () async {
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      free = {usbDir.path: 3 * gb};
      final s = (await open())!;
      expect(s.volume, isNull);
      expect(LiveStore.status.value!.why, StoreWhy.usbSmall);
      await s.dispose();
    });

    /// Lo que sale por el registro mientras se hace [body].
    Future<List<String>> logged(Future<void> Function() body) async {
      final lines = <String>[];
      final print = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) => lines.add(m ?? '');
      try {
        await body();
      } finally {
        debugPrint = print;
      }
      return lines;
    }

    String label() =>
        storeStatusLabel(AppLocalizationsEs(), LiveStore.status.value);

    test('USB lento de verdad (las cuatro sondas lentas): interna con '
        'usbSlow, se avisa, y no se mide más hasta que caduca o se saca',
        () async {
      var measured = 0;
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      LiveStore.speedOverride = (_) async {
        measured++;
        return 0.5 * mb;
      };
      free = {usbDir.path: 58 * gb};
      // Dos sondas lentas en la apertura: este canal va a la interna, pero
      // aún no es un veredicto; no se avisa, Ajustes dice que se está
      // comprobando y queda un reintento para dentro de 12 s.
      final a = (await open())!;
      expect(measured, 2);
      expect(a.volume, isNull);
      expect(a.directory!.path, startsWith(internal.path));
      expect(LiveStore.probing('1A2B-3C4D'), isTrue);
      expect(notices, isEmpty);
      expect(LiveStore.status.value!.kind, StoreKind.internal);
      expect(LiveStore.status.value!.why, StoreWhy.usbSlow);
      expect(LiveStore.status.value!.probing, isTrue);
      expect(label(), contains('Comprobando la velocidad del USB'));
      expect(label(), isNot(contains('demasiado despacio')));
      expect(retries.single.$1, LiveStore.probeRetryFirst);
      // Otro canal mientras tanto: no se mide otra vez por abrirlo.
      final a2 = (await open())!;
      expect(measured, 2);
      expect(notices, isEmpty);
      await a2.dispose();
      await retry();
      expect(measured, 3);
      expect(LiveStore.probing('1A2B-3C4D'), isTrue);
      expect(LiveStore.status.value!.probing, isTrue);
      expect(retries.single.$1, LiveStore.probeRetryNext);
      await retry();
      expect(measured, 4);
      expect(retries, isEmpty);
      expect(LiveStore.probing('1A2B-3C4D'), isFalse);
      // Ajustes lo cuenta ya, sin abrir otro canal: lento de verdad.
      expect(LiveStore.status.value!.probing, isFalse);
      expect(LiveStore.status.value!.why, StoreWhy.usbSlow);
      expect(label(), contains('demasiado despacio'));
      // Y en el canal siguiente se avisa.
      final b = (await open())!;
      expect(measured, 4);
      expect(b.volume, isNull);
      expect(LiveStore.status.value!.why, StoreWhy.usbSlow);
      expect(notices, [LiveShiftNotice.storageSlow]);
      await a.dispose();
      await b.dispose();
      // Pidiendo solo USB, lento tampoco vale: en memoria, no en la interna.
      final c = (await open(pref: StorePref.usb))!;
      expect(c.inMemory, isTrue);
      await c.dispose();
      // Se saca y se pone otro (o el mismo): se vuelve a medir.
      LiveStore.scanOverride = () async => const StoreScan();
      await LiveStore.scan();
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      LiveStore.speedOverride = (_) async {
        measured++;
        return 20.0 * mb;
      };
      final d = (await open())!;
      expect(measured, 5);
      expect(d.volume, isNotNull);
      await d.dispose();
    });

    test('una racha corta (el caso de la TV: 1,4 y enseguida 11,8 MiB/s): la '
        'segunda sonda, en el acto, lo arregla y ESTE canal ya usa el USB',
        () async {
      final rates = [1.4 * mb, 11.8 * mb];
      var measured = 0;
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      LiveStore.speedOverride = (_) async => rates[measured++];
      free = {usbDir.path: 58 * gb};
      final lines = await logged(() async {
        final a = (await open())!;
        expect(a.volume, isNotNull);
        expect(a.directory!.path, startsWith(usbDir.path));
        await a.dispose();
      });
      expect(measured, 2);
      expect(retries, isEmpty);
      expect(notices, isEmpty);
      expect(LiveStore.status.value!.kind, StoreKind.usb);
      expect(LiveStore.status.value!.why, isNull);
      expect(LiveStore.status.value!.probing, isFalse);
      // El tope de ese USB (FAT32: 3,5 GB por archivo) queda para Ajustes.
      expect(LiveStore.status.value!.holes, isFalse);
      expect(LiveStore.status.value!.budgetBytes, 3584 * mb);
      expect(
          liveShiftOptionLabel(
              AppLocalizationsEs(), 15, LiveStore.status.value),
          '15 min');
      expect(
          liveShiftHelp(AppLocalizationsEs(), null, LiveStore.status.value),
          contains('puede ocupar hasta 3,5 GB del USB'));
      final probes = lines.where((l) => l.contains('almacen sonda=')).toList();
      expect(probes, hasLength(2), reason: '$lines');
      expect(
          probes[0],
          allOf(contains('sonda=1A2B'), contains('intento=1'),
              contains('escritura_mb_s=1.4'), contains('resultado=reintento')));
      expect(
          probes[1],
          allOf(contains('intento=2'), contains('escritura_mb_s=11.8'),
              contains('resultado=vale')));
      expect(lines.where((l) => l.contains('descarta=')), isEmpty);
    });

    test('una racha larga (dos lentas y luego rápida): el canal abierto no '
        'cambia de sitio, Ajustes deja de decir «comprobando» al acabar el '
        'reintento y el canal SIGUIENTE usa el USB, sin aviso', () async {
      final rates = [1.4 * mb, 1.0 * mb, 11.8 * mb];
      var measured = 0;
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      LiveStore.speedOverride = (_) async => rates[measured++];
      free = {usbDir.path: 58 * gb};
      late LiveShiftSession a;
      final lines = await logged(() async {
        a = (await open())!;
        expect(a.volume, isNull);
        expect(a.directory!.path, startsWith(internal.path));
        expect(LiveStore.status.value!.probing, isTrue);
        expect(label(), contains('Comprobando'));
        await retry();
      });
      expect(measured, 3);
      expect(retries, isEmpty);
      // El canal que estaba abierto sigue donde estaba...
      expect(a.volume, isNull);
      expect(a.directory!.path, startsWith(internal.path));
      // ...y Ajustes ya no cuenta ni «comprobando» ni «lento».
      expect(LiveStore.status.value!.kind, StoreKind.internal);
      expect(LiveStore.status.value!.probing, isFalse);
      expect(LiveStore.status.value!.why, isNull);
      expect(label(), isNot(contains('Comprobando')));
      expect(label(), isNot(contains('despacio')));
      // Dice lo que va a pasar: el USB vale y entra en el canal siguiente.
      expect(LiveStore.status.value!.usbNext, isTrue);
      expect(label(), contains('memoria interna'));
      expect(label(), contains('se usará en el siguiente canal'));
      await a.dispose();
      final b = (await open())!;
      expect(b.volume, isNotNull);
      expect(LiveStore.status.value!.kind, StoreKind.usb);
      expect(measured, 3);
      expect(notices, isEmpty);
      await b.dispose();
      expect(
          lines,
          contains(allOf(contains('sitio=internal'),
              contains('motivo=usbSlow'), contains('midiendo=si'))));
      expect(
          lines,
          contains(allOf(contains('almacen sonda='), contains('intento=3'),
              contains('resultado=vale'))));
    });

    test('«Almacenamiento USB» con la primera medida lenta: el canal queda '
        'en memoria y se DICE que se está comprobando; luego, al USB',
        () async {
      final rates = [1.4 * mb, 1.0 * mb, 11.8 * mb];
      var measured = 0;
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      LiveStore.speedOverride = (_) async => rates[measured++];
      free = {usbDir.path: 58 * gb};
      final a = (await open(pref: StorePref.usb))!;
      expect(a.inMemory, isTrue);
      expect(internal.listSync(), isEmpty);
      expect(notices, [LiveShiftNotice.storageChecking]);
      expect(label(), contains('Comprobando'));
      await a.dispose();
      await retry();
      // Era una racha: Ajustes no se queda en «memoria» sin más.
      expect(LiveStore.status.value!.kind, StoreKind.memory);
      expect(LiveStore.status.value!.why, isNull);
      expect(label(), contains('se usará en el siguiente canal'));
      notices.clear();
      final b = (await open(pref: StorePref.usb))!;
      expect(b.volume, isNotNull);
      expect(notices, isEmpty);
      expect(label(), isNot(contains('siguiente canal')));
      await b.dispose();
    });

    test('dos volúmenes midiéndose: el veredicto del pequeño no apaga el '
        '«Comprobando…» del grande, que es el que se cuenta', () async {
      final seen = <String, int>{};
      LiveStore.scanOverride = () async =>
          StoreScan(usb: [usb('468A-0001'), usb('B0B0-0002')]);
      LiveStore.speedOverride = (root) async {
        final big = root.path.contains('468A-0001');
        final n = seen.update(big ? 'a' : 'b', (v) => v + 1, ifAbsent: () => 1);
        // El grande, siempre lento; el otro, bien a la tercera.
        return !big && n >= 3 ? 12.0 * mb : 0.5 * mb;
      };
      free = {'468A-0001': 58 * gb, 'B0B0-0002': 40 * gb};
      final a = (await open())!;
      expect(a.volume, isNull);
      expect(LiveStore.status.value!.probing, isTrue);
      expect(LiveStore.status.value!.probingVolume, '468A-0001');
      expect(retries, hasLength(2));
      // Llega antes el veredicto del pequeño («vale»).
      final (_, small) = retries.removeAt(1);
      await small();
      expect(LiveStore.probing('B0B0-0002'), isFalse);
      expect(LiveStore.status.value!.probing, isTrue,
          reason: 'sigue midiéndose el grande');
      expect(LiveStore.status.value!.why, StoreWhy.usbSlow);
      expect(LiveStore.status.value!.usbNext, isFalse);
      expect(label(), contains('Comprobando'));
      // Y el del grande: lento de verdad.
      await retry();
      await retry();
      expect(LiveStore.status.value!.probing, isFalse);
      expect(LiveStore.status.value!.why, StoreWhy.usbSlow);
      expect(label(), contains('demasiado despacio'));
      await a.dispose();
    });

    test('el veredicto del USB llega mientras se mira la interna (después '
        'de descartarlo, antes de contar dónde se guarda): no queda '
        '«Comprobando…» pegado ni se avisa de más', () async {
      for (final ends in ['vale', 'lento']) {
        LiveStore.debugReset();
        hooks();
        LiveStore.limitProbeOverride = (_) async => true;
        notices.clear();
        var measured = 0;
        LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
        LiveStore.speedOverride = (_) async =>
            ++measured >= 3 && ends == 'vale' ? 12.0 * mb : 0.5 * mb;
        free = {usbDir.path: 58 * gb};
        final lines = await logged(() async {
          final s = (await LiveShiftSession.open(
            engine: engine,
            minutes: 15,
            pref: StorePref.auto,
            freeSpace: freeOf,
            canPunch: (root) async {
              if (!root.path.startsWith(internal.path)) return false;
              // Justo aquí, con el USB ya descartado como «provisional»,
              // acaban los reintentos en segundo plano.
              expect(LiveStore.probing('1A2B-3C4D'), isTrue);
              while (retries.isNotEmpty) {
                await retry();
              }
              expect(LiveStore.probing('1A2B-3C4D'), isFalse);
              return true;
            },
            onNotice: notices.add,
          ))!;
          expect(s.volume, isNull);
          expect(s.directory!.path, startsWith(internal.path));
          await s.dispose();
        });
        final status = LiveStore.status.value!;
        expect(status.kind, StoreKind.internal, reason: ends);
        expect(status.probing, isFalse, reason: ends);
        expect(status.probingVolume, isNull, reason: ends);
        expect(label(), isNot(contains('Comprobando')), reason: ends);
        expect(lines.where((l) => l.contains('midiendo=si')), isEmpty,
            reason: ends);
        expect(notices, isNot(contains(LiveShiftNotice.storageChecking)));
        if (ends == 'vale') {
          expect(measured, 3);
          expect(status.why, isNull);
          expect(status.usbNext, isTrue);
          expect(label(), contains('se usará en el siguiente canal'));
          expect(notices, isEmpty);
        } else {
          expect(measured, 4);
          expect(status.why, StoreWhy.usbSlow);
          expect(status.usbNext, isFalse);
          expect(label(), contains('demasiado despacio'));
          expect(notices, [LiveShiftNotice.storageSlow]);
        }
      }
    });

    test('tope duro con el reloj de verdad: un USB que se atasca no para la '
        'apertura más de 3 s; la sonda acaba sola y borra su archivo; y quien '
        'llega con ella en marcha tampoco espera más', () async {
      LiveStore.speedOverride = null;
      // Cada muestra tarda 1,2 s: la primera sonda sale lenta a los ~2,4 s y
      // la segunda, en el acto, aún está escribiendo cuando vence el tope.
      LiveStore.probeStall =
          () => Future<void>.delayed(const Duration(milliseconds: 1200));
      final root = Directory('${usbDir.path}/atasco')..createSync();
      final took = Stopwatch()..start();
      final slow = await LiveStore.isSlow('1A2B-3C4D', root);
      final waited = took.elapsed;
      expect(slow, isTrue);
      expect(LiveStore.probing('1A2B-3C4D'), isTrue);
      expect(waited, greaterThanOrEqualTo(const Duration(milliseconds: 2900)));
      expect(waited, lessThan(const Duration(milliseconds: 3400)));
      // La sonda sigue en segundo plano, con su archivo.
      expect(LiveStore.probeFile(root).existsSync(), isTrue);
      expect(retries, isEmpty);
      // Otro canal llega con esa sonda en marcha: espera, pero no más de 3 s.
      LiveStore.probeStall =
          () => Future<void>.delayed(const Duration(milliseconds: 4000));
      final other = Directory('${usbDir.path}/atasco2')..createSync();
      final first = LiveStore.isSlow('5E6F-7A8B', other);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final again = Stopwatch()..start();
      expect(await LiveStore.isSlow('5E6F-7A8B', other), isTrue);
      expect(again.elapsed, lessThan(const Duration(milliseconds: 3400)));
      expect(again.elapsed,
          greaterThanOrEqualTo(const Duration(milliseconds: 2500)));
      expect(await first, isTrue);
      // La primera acabó sola: dos intentos, reintento dejado y sin archivo.
      for (var i = 0; i < 40 && retries.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(retries, isNotEmpty);
      expect(LiveStore.probeFile(root).existsSync(), isFalse);
      // Se suelta lo que quede antes de que la prueba borre las carpetas.
      LiveStore.probeStall = null;
      for (var i = 0;
          i < 100 && LiveStore.probeFile(other).existsSync();
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(LiveStore.probeFile(other).existsSync(), isFalse);
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('el barrido al abrir un canal no borra la sonda que se está '
        'escribiendo; las que quedaron de otro proceso, sí', () async {
      final gate = Completer<void>();
      LiveStore.probeStall = () => gate.future;
      final stale = File('${internal.path}/.sonda-999999')
        ..writeAsBytesSync([1]);
      final mine = LiveStore.probeFile(internal);
      final measuring = LiveStore.measureWrite(internal);
      for (var i = 0; i < 50 && !mine.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(mine.existsSync(), isTrue);
      expect(LiveStore.probeInFlight(mine.path), isTrue);
      await LiveShiftSession.sweep(usb: false);
      expect(mine.existsSync(), isTrue, reason: 'la sonda en vuelo se respeta');
      expect(stale.existsSync(), isFalse);
      gate.complete();
      expect(await measuring, isNotNull);
      expect(mine.existsSync(), isFalse);
      expect(LiveStore.probeInFlight(mine.path), isFalse);
    });

    test('quien pregunta mientras se está midiendo (el arranque de la app y '
        'el primer canal) espera a esa medida: ni «lento» de más ni dos sondas',
        () async {
      var measured = 0;
      final gate = Completer<void>();
      LiveStore.speedOverride = (_) async {
        measured++;
        await gate.future;
        return 12.0 * mb;
      };
      final root = Directory('${usbDir.path}/espera')..createSync();
      final first = LiveStore.isSlow('1A2B-3C4D', root);
      await Future<void>.delayed(Duration.zero);
      final second = LiveStore.isSlow('1A2B-3C4D', root);
      await Future<void>.delayed(Duration.zero);
      gate.complete();
      expect(await first, isFalse);
      expect(await second, isFalse);
      expect(measured, 1);
    });

    test('«lento» caduca a los 10 min y se vuelve a medir; las sondas tienen '
        'un tope de escritura por hora', () async {
      var measured = 0;
      var rate = 0.5 * mb;
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      LiveStore.speedOverride = (_) async {
        measured++;
        return rate;
      };
      free = {usbDir.path: 58 * gb};
      Future<bool> onUsbNow() async {
        final s = (await open())!;
        final there = s.volume != null;
        await s.dispose();
        return there;
      }

      expect(await onUsbNow(), isFalse);
      await retry();
      await retry();
      expect(measured, 4);
      // Dentro de los 10 min no se vuelve a medir.
      now = now.add(const Duration(minutes: 9));
      expect(await onUsbNow(), isFalse);
      expect(measured, 4);
      // Caducado: nueva ronda. Sigue lento las cuatro veces.
      now = now.add(const Duration(minutes: 2));
      expect(await onUsbNow(), isFalse);
      expect(measured, 6);
      await retry();
      await retry();
      expect(measured, 8);
      // Vuelve a caducar, pero ya se han escrito ocho sondas en esta hora:
      // no se mide (no se desgasta el USB), y sigue valiendo «lento».
      now = now.add(const Duration(minutes: 11));
      expect(await onUsbNow(), isFalse);
      expect(measured, 8);
      expect(retries, isEmpty);
      expect(LiveStore.probeHourlyBytes, lessThanOrEqualTo(26 * mb));
      // Pasada la hora vuelve a haber cupo; y ahora el USB va bien.
      now = now.add(const Duration(minutes: 45));
      rate = 12.0 * mb;
      expect(await onUsbNow(), isTrue);
      expect(measured, 9);
      // «Vale» no caduca: no se gasta en volver a medir uno bueno.
      now = now.add(const Duration(hours: 3));
      expect(await onUsbNow(), isTrue);
      expect(measured, 9);
    });

    test('se saca el USB con un reintento pendiente: el reintento no escribe',
        () async {
      var measured = 0;
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      LiveStore.speedOverride = (_) async {
        measured++;
        return 0.5 * mb;
      };
      free = {usbDir.path: 58 * gb};
      await (await open())!.dispose();
      LiveStore.scanOverride = () async => const StoreScan();
      await LiveStore.scan();
      await retry();
      expect(measured, 2);
      expect(retries, isEmpty);
    });

    test('la sonda de verdad, varias veces seguidas: nunca queda su archivo, '
        'que lleva el número del proceso', () async {
      final dir = Directory('${usbDir.path}/sondas')..createSync();
      expect(LiveStore.probeFile(dir).path, '${dir.path}/.sonda-$pid');
      for (var i = 0; i < 3; i++) {
        expect(
            await LiveStore.measureWrite(dir,
                budget: i == 0 ? LiveStore.probeBudget : Duration.zero),
            isNotNull);
        expect(dir.listSync(), isEmpty);
      }
    });

    test('la sonda de velocidad de verdad: escribe, mide y no deja nada',
        () async {
      final dir = Directory('${usbDir.path}/sonda')..createSync();
      final rate = await LiveStore.measureWrite(dir);
      expect(rate, isNotNull);
      expect(rate!, greaterThan(0));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(dir.listSync(), isEmpty);
      // Una carpeta en la que no se puede escribir: no se sabe (no «lento»).
      expect(
          await LiveStore.measureWrite(Directory('${usbDir.path}/no/existe')),
          isNull);
    });

    test('la sonda: vale la mediana; una muestra rara no decide', () {
      expect(LiveStore.medianRate([]), isNull);
      expect(LiveStore.medianRate([3.0 * mb]), 3.0 * mb);
      expect(LiveStore.medianRate([2.0 * mb, 4.0 * mb]), 3.0 * mb);
      // Un tropiezo (0,4) entre dos buenas no hace «lento» al volumen...
      expect(LiveStore.medianRate([2.6 * mb, 0.4 * mb, 2.4 * mb]), 2.4 * mb);
      // ...ni un golpe de suerte (la caché) hace rápido a uno lento.
      expect(LiveStore.medianRate([0.5 * mb, 30.0 * mb, 0.6 * mb]), 0.6 * mb);
      // Gasta menos que la escritura única de 4 MiB de antes.
      expect(LiveStore.probeBytes, lessThan(4 * mb));
    });

    test('el mínimo es el canal más gordo (12 Mbit/s) con un 25 % de margen',
        () {
      expect(LiveStore.minWriteBytesPerSecond, 15 * 1000 * 1000 ~/ 8);
    });

    test('un USB de 2,4 MiB/s (dos veces un canal HD) vale: no es lento',
        () async {
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      LiveStore.speedOverride = (_) async => 2.4 * mb;
      free = {usbDir.path: 58 * gb};
      final s = (await open(holes: false))!;
      expect(s.volume, isNotNull);
      expect(s.directory!.path, startsWith(usbDir.path));
      expect(LiveStore.status.value!.kind, StoreKind.usb);
      expect(LiveStore.status.value!.why, isNull);
      expect(notices, isEmpty);
      await s.dispose();
    });

    test('justo por debajo del mínimo sigue siendo lento', () async {
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      LiveStore.speedOverride =
          (_) async => LiveStore.minWriteBytesPerSecond - 1.0;
      free = {usbDir.path: 58 * gb};
      final a = (await open())!;
      expect(a.volume, isNull);
      expect(LiveStore.status.value!.why, StoreWhy.usbSlow);
      await a.dispose();
      LiveStore.debugReset();
      hooks();
      LiveStore.limitProbeOverride = (_) async => true;
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      LiveStore.speedOverride =
          (_) async => LiveStore.minWriteBytesPerSecond.toDouble();
      final b = (await open())!;
      expect(b.volume, isNotNull);
      await b.dispose();
    });

    test('dos volúmenes, el grande lento y uno diminuto: el motivo es el del '
        'grande, y el registro dice por qué se descartó cada uno', () async {
      // El caso de la TV: NTFS de 58 GB lento + FAT de 0,9 MB, en ese orden
      // y en el contrario (el motivo no depende de cuál se mire el último).
      for (final order in [
        ['468A-0001', 'F00D-0002'],
        ['F00D-0002', '468A-0001'],
      ]) {
        LiveStore.debugReset();
        hooks();
        LiveStore.limitProbeOverride = (_) async => true;
        notices.clear();
        LiveStore.scanOverride =
            () async => StoreScan(usb: [for (final id in order) usb(id)]);
        LiveStore.speedOverride = (_) async => 0.5 * mb;
        free = {'468A-0001': 58 * gb, 'F00D-0002': 900 * 1024};
        final lines = <String>[];
        final print = debugPrint;
        debugPrint = (String? m, {int? wrapWidth}) => lines.add(m ?? '');
        final LiveShiftSession s;
        try {
          // Lento de verdad: las tres sondas, y el canal que se abre después.
          await (await open())!.dispose();
          await retry();
          await retry();
          lines.clear();
          s = (await open())!;
        } finally {
          debugPrint = print;
        }
        expect(s.volume, isNull, reason: '$order');
        expect(LiveStore.status.value!.kind, StoreKind.internal);
        expect(LiveStore.status.value!.why, StoreWhy.usbSlow,
            reason: '$order');
        expect(notices, [LiveShiftNotice.storageSlow], reason: '$order');
        final dropped =
            lines.where((l) => l.contains('almacen descarta=')).toList();
        expect(dropped, hasLength(2), reason: '$lines');
        expect(
            dropped,
            contains(allOf(contains('volumen=468A'),
                contains('motivo=usbSlow'), contains('libreMB=59392'))));
        expect(
            dropped,
            contains(allOf(contains('volumen=F00D'),
                contains('motivo=usbSmall'), contains('libreMB=0'))));
        expect(
            lines,
            contains(allOf(contains('sitio=internal'),
                contains('motivo=usbSlow'))));
        await s.dispose();
      }
    });

    test('el grande en cuarentena y uno diminuto: el motivo es el del '
        'grande («falló»), no «USB pequeño»', () async {
      for (final order in [
        ['468A-0001', 'F00D-0002'],
        ['F00D-0002', '468A-0001'],
      ]) {
        LiveStore.debugReset();
        hooks();
        LiveStore.limitProbeOverride = (_) async => true;
        LiveStore.scanOverride =
            () async => StoreScan(usb: [for (final id in order) usb(id)]);
        free = {'468A-0001': 58 * gb, 'F00D-0002': 900 * 1024};
        LiveStore.markFailed('468A-0001');
        final s = (await open())!;
        expect(s.volume, isNull);
        expect(LiveStore.status.value!.why, StoreWhy.usbFailed,
            reason: '$order');
        await s.dispose();
      }
    });

    test('uno pequeño en cuarentena y otro con más sitio pero sin llegar: el '
        'motivo es el del que tiene más sitio', () async {
      LiveStore.scanOverride = () async =>
          StoreScan(usb: [usb('AAAA-0001'), usb('BBBB-0002')]);
      free = {'AAAA-0001': 300 * mb, 'BBBB-0002': 100 * mb};
      LiveStore.markFailed('BBBB-0002');
      final s = (await open())!;
      expect(s.volume, isNull);
      expect(LiveStore.status.value!.why, StoreWhy.usbSmall);
      await s.dispose();
    });

    test('dos USB: el que más sitio tiene', () async {
      LiveStore.scanOverride = () async =>
          StoreScan(usb: [usb('AAAA-0001'), usb('BBBB-0002')]);
      free = {'AAAA-0001': 10 * gb, 'BBBB-0002': 40 * gb};
      final s = (await open())!;
      expect(s.volume!.id, 'BBBB-0002');
      await s.dispose();
    });

    test('un USB que falló no se usa hasta que se saca y se vuelve a poner',
        () async {
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      free = {usbDir.path: 58 * gb};
      LiveStore.markFailed('1A2B-3C4D');
      expect(LiveStore.status.value!.why, StoreWhy.usbFailed);
      final a = (await open())!;
      expect(a.volume, isNull);
      expect(LiveStore.status.value!.why, StoreWhy.usbFailed);
      await a.dispose();
      // Se saca…
      LiveStore.scanOverride = () async => const StoreScan();
      final b = (await open())!;
      expect(LiveStore.status.value!.why, StoreWhy.noUsb);
      await b.dispose();
      // …y se vuelve a enchufar: el siguiente canal ya va al USB.
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      final c = (await open())!;
      expect(c.volume, isNotNull);
      await c.dispose();
    });

    test('si sigue montado pero falla, se vuelve a probar pasado un rato',
        () async {
      var at = DateTime(2027, 1, 1, 21);
      LiveStore.clock = () => at;
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      free = {usbDir.path: 58 * gb};
      LiveStore.markFailed('1A2B-3C4D');
      at = at.add(const Duration(minutes: 10));
      final a = (await open())!;
      expect(a.volume, isNull);
      await a.dispose();
      at = at.add(const Duration(minutes: 6));
      final b = (await open())!;
      expect(b.volume, isNotNull);
      await b.dispose();
    });

    test('la app en un USB adoptado: «interna» ya es el USB, y si es lento, '
        'en memoria', () async {
      LiveStore.scanOverride =
          () async => const StoreScan(internalAdopted: true);
      final a = (await open())!;
      expect(a.volume, isNull);
      expect(a.inMemory, isFalse);
      expect(LiveStore.status.value!.adopted, isTrue);
      expect(LiveStore.status.value!.kind, StoreKind.internal);
      await a.dispose();
      LiveStore.debugReset();
      LiveStore.scanOverride =
          () async => const StoreScan(internalAdopted: true);
      hooks();
      LiveStore.speedOverride = (_) async => 0.3 * mb;
      final b = (await open())!;
      expect(b.inMemory, isTrue);
      expect(LiveStore.status.value!.why, StoreWhy.slow);
      // Aún sin confirmar: se dice que se está comprobando, no «lento».
      expect(notices, [LiveShiftNotice.storageChecking]);
      expect(LiveStore.status.value!.probing, isTrue);
      await b.dispose();
      await retry();
      await retry();
      notices.clear();
      final c = (await open())!;
      expect(c.inMemory, isTrue);
      expect(LiveStore.status.value!.why, StoreWhy.slow);
      expect(LiveStore.status.value!.probing, isFalse);
      expect(notices, [LiveShiftNotice.storageSlow]);
      await c.dispose();
    });

    test('restos de otra sesión: se barren en la interna Y en el USB, '
        'también si se enchufa después; lo que no es de la app no se toca',
        () async {
      final v = usb();
      Directory('${v.shiftRoot.path}/s999_0').createSync(recursive: true);
      File('${v.shiftRoot.path}/s999_0/mpv-cache.dat')
          .writeAsBytesSync(List.filled(1000, 1));
      Directory('${internal.path}/s998_0').createSync(recursive: true);
      // Cosas del dueño en el USB, fuera de la carpeta del retroceso.
      final theirs = File('${usbDir.path}/1A2B-3C4D/pelicula.mkv')
        ..writeAsStringSync('suya');
      final recording = File('${v.filesPath}/recordings/Canal-1.ts')
        ..createSync(recursive: true);
      // Al arrancar aún no está enchufado: solo se limpia la interna.
      await LiveShiftSession.startUp(minutes: 15, freeSpace: freeOf);
      expect(internal.listSync(), isEmpty);
      expect(v.shiftRoot.listSync(), hasLength(1));
      // Se enchufa: el siguiente canal barre sus restos antes de medir.
      LiveStore.scanOverride = () async => StoreScan(usb: [v]);
      free = {usbDir.path: 58 * gb};
      final s = (await open())!;
      expect(v.shiftRoot.listSync().map((f) => f.path), [s.directory!.path]);
      await s.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(v.shiftRoot.listSync(), isEmpty);
      expect(theirs.existsSync(), isTrue);
      expect(recording.existsSync(), isTrue);
    });

    test('carpeta de almacén para grabar: la del USB, con su máximo por '
        'archivo', () async {
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      LiveStore.freeBytesOverride = (_) async => 58 * gb;
      final folder = (await LiveStore.recordingsFolder(StorePref.auto))!;
      expect(folder.directory.path, '${usb().filesPath}/recordings');
      expect(folder.directory.existsSync(), isTrue);
      expect(folder.directory.listSync(), isEmpty);
      expect(folder.internal, isFalse);
      expect(folder.maxFileBytes, kFat32MaxFileBytes);
      expect(folder.freeBytes, 58 * gb);
      expect(folder.reserveBytes, LiveStore.usbReserveBytes);
      // «Caben unas N h»: lo libre menos el margen, a 6 Mb/s (45 MB/min).
      expect(LiveStore.fits(folder)!.inHours, 21);
      expect(LiveStore.fits(folder, bytesPerSecond: 1500 * 1024)!.inHours, 11);
      // Una carpeta elegida a mano en ese mismo USB: mismo volumen y límite.
      final own = await LiveStore.describe(
          Directory('${usbDir.path}/1A2B-3C4D/mis grabaciones'));
      expect(own.volume!.id, '1A2B-3C4D');
      expect(own.internal, isFalse);
      expect(own.maxFileBytes, kFat32MaxFileBytes);
      // Y una de la memoria de la app: sin límite, con su margen de 1 GB.
      final inner = await LiveStore.describe(Directory('${internal.path}/rec'));
      expect(inner.internal, isTrue);
      expect(inner.volume, isNull);
      expect(inner.maxFileBytes, isNull);
      expect(inner.reserveBytes, kLiveShiftReserveBytes);
      expect(await LiveStore.mounted('1A2B-3C4D'), isTrue);
      expect(await LiveStore.mounted('FFFF-0000'), isFalse);
      expect(await LiveStore.recordingsFolder(StorePref.internal), isNull);
      LiveStore.markFailed('1A2B-3C4D');
      expect(await LiveStore.recordingsFolder(StorePref.auto), isNull);
      LiveStore.debugReset();
      expect(await LiveStore.recordingsFolder(StorePref.usb), isNull,
          reason: 'sin USB: quien graba usa su carpeta');
    });

    test('carpeta de almacén para grabar: ni un USB lento ni uno sin sitio; '
        'y en la carpeta de grabaciones no queda ninguna sonda', () async {
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      LiveStore.limitProbeOverride = null; // la pregunta de verdad
      LiveStore.freeBytesOverride = (_) async => 58 * gb;
      final ok = (await LiveStore.recordingsFolder(StorePref.auto))!;
      expect(ok.directory.listSync(), isEmpty);
      await LiveStore.describe(ok.directory);
      expect(ok.directory.listSync(), isEmpty);
      // Poco sitio: 600 MB no dan para el margen y media hora.
      LiveStore.freeBytesOverride = (_) async => 600 * mb;
      expect(await LiveStore.recordingsFolder(StorePref.auto), isNull);
      // Lento.
      LiveStore.debugReset();
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      LiveStore.freeBytesOverride = (_) async => 58 * gb;
      LiveStore.speedOverride = (_) async => 1.0 * mb;
      expect(await LiveStore.recordingsFolder(StorePref.usb), isNull);
    });

    test('las grabaciones se listan de TODOS los USB montados, diga lo que '
        'diga ahora el ajuste', () async {
      final a = usb('AAAA-0001'), b = usb('BBBB-0002'), c = usb('CCCC-0003');
      Directory('${a.filesPath}/recordings').createSync(recursive: true);
      Directory('${b.filesPath}/recordings').createSync(recursive: true);
      LiveStore.scanOverride = () async => StoreScan(usb: [a, b, c]);
      LiveStore.markFailed('BBBB-0002');
      final all = await LiveStore.recordingFolders();
      expect(all.map((d) => d.path), [
        '${a.filesPath}/recordings',
        '${b.filesPath}/recordings',
      ]);
      expect(Directory('${c.filesPath}/recordings').existsSync(), isFalse,
          reason: 'listar no crea nada');
    });

    test('las palabras de `qa_store` se unen con «+»: la orden `qa_pref` '
        'parte por comas', () {
      final sent = parseQaIntent(extras: {
        'qa_pref': 'qa_store=s:presente+fat32,qa_store_cap_mb=60',
      }).cast<QaPref>().toList();
      expect(sent.map((p) => (p.key, p.value)),
          [('qa_store', 'presente+fat32'), ('qa_store_cap_mb', 60)]);
      expect(LiveStore.qaWords(sent.first.value as String),
          {'presente', 'fat32'});
      // Con coma no llega: la segunda palabra se toma por otra preferencia.
      expect(parseQaIntent(extras: {'qa_pref': 'qa_store=s:presente,fat32'}),
          contains(isA<QaInvalid>()));
      // Dejarlo limpio.
      final clean = parseQaIntent(extras: {
        'qa_pref': 'qa_store=s:,qa_free_mb=-1,qa_store_cap_mb=0',
      }).cast<QaPref>().toList();
      expect(clean.map((p) => p.value), ['', -1, 0]);
      expect(LiveStore.qaWords(''), isEmpty);
      expect(LiveStore.qaWords('lento, ausente'), {'lento', 'ausente'});
    });

    test('en los registros, el volumen va abreviado', () {
      expect(LiveStore.shortId('1A2B-3C4D'), '1A2B');
      expect(LiveStore.shortId('0f3a9c1e-7b2d-4c55-9a10-aabbccddeeff'), '0f3a');
      expect(LiveStore.shortId(StoreVolume.internalId), 'interna');
      expect(LiveStore.shortId('QA'), 'QA');
    });
  });

  group('recorte sin huecos (FAT32, NTFS, exFAT)', () {
    test('viendo el directo: al acercarse al tope empieza un archivo nuevo; '
        'nunca se pasa del tope ni se pide liberar trozos', () async {
      final s = onUsb();
      await s.applyOptions();
      var most = 0;
      for (var i = 0; i < 300; i++) {
        await live(s, 1);
        if (engine.fileBytes > most) most = engine.fileBytes;
      }
      // 1 MB/s con tope de 100 MB: rota a los 90 MB, unas tres veces.
      expect(engine.reopened, 3);
      expect(most, lessThanOrEqualTo(100 * mb));
      expect(notices.toSet(), {LiveShiftNotice.rotated});
      expect(s.exhausted, isFalse);
      expect(engine.props['cache-on-disk'], 'yes');
      // Tras rotar se puede retroceder lo que lleve el archivo nuevo.
      final v = s.state.value!;
      expect(v.inMemory, isFalse);
      expect(v.available.inSeconds, inInclusiveRange(1, 95));
      await s.dispose();
    });

    test('lo retrocedible llega a la ventana entera entre dos reinicios',
        () async {
      // 15 min a 1 MB/s son 900 MB: con 2 GB de tope caben de sobra.
      final s = onUsb(budget: 2 * gb);
      await s.applyOptions();
      await live(s, 1000);
      expect(engine.reopened, 0);
      expect(s.state.value!.available, const Duration(minutes: 15));
      await s.dispose();
    });

    test('yendo por detrás con el archivo lleno: no se tira lo que se ve; '
        'se deja de recibir y se rota al alcanzar el final', () async {
      final s = onUsb();
      await s.applyOptions();
      await live(s, 60);
      await s.seekBehind(const Duration(seconds: 40));
      // Sigue viendo 40 s por detrás: el archivo llega al tope.
      await live(s, 45);
      expect(engine.fileBytes, greaterThanOrEqualTo(100 * mb));
      expect(engine.reopened, 0, reason: 'no se le echa al directo');
      expect(engine.props['cache-secs'], '1', reason: 'deja de recibir');
      expect(notices, isEmpty);
      // Ya no llega nada nuevo; la imagen alcanza el final de lo guardado.
      final end = engine.end;
      for (var i = 0; i < 60 && engine.reopened == 0; i++) {
        if (engine.pos < end - 1) engine.pos += 1;
        now = now.add(const Duration(seconds: 1));
        await s.tick();
      }
      expect(engine.reopened, 1);
      expect(notices, [LiveShiftNotice.rotated]);
      expect(s.exhausted, isFalse);
      await s.dispose();
    });

    test('el archivo deja de crecer al llegar a un tamaño grande y el '
        'volumen sigue escribiendo: es su máximo por archivo; se aprende y '
        'se rota', () async {
      LiveShiftSession.fileLimitFloor = 20 * mb;
      final s = onUsb(budget: 10 * gb);
      await s.applyOptions();
      await live(s, 30);
      engine.writeFails = true;
      await live(s, 14);
      expect(engine.reopened, 1);
      expect(notices, [LiveShiftNotice.rotated]);
      expect(s.exhausted, isFalse);
      expect(LiveStore.fileLimit(s.volume), 30 * mb);
      expect(LiveStore.failed(s.volume!.id), isFalse);
      // Con el máximo aprendido, el siguiente archivo rota ANTES de llegar.
      engine.writeFails = false;
      now = now.add(const Duration(minutes: 1));
      var most = 0;
      for (var i = 0; i < 40; i++) {
        await live(s, 1);
        if (engine.fileBytes > most) most = engine.fileBytes;
      }
      expect(engine.reopened, 2);
      expect(most, lessThan(30 * mb));
      await s.dispose();
    });
  });

  group('el tope es de verdad', () {
    test('una reapertura que no llega a hacerse (había otra en curso): se '
        'insiste hasta ver el archivo nuevo; no crece sin fin', () async {
      final s = onUsb();
      await s.applyOptions();
      engine.discardReopen = true;
      await live(s, 100);
      expect(engine.reopened, greaterThanOrEqualTo(2));
      engine.discardReopen = false;
      var most = 0;
      for (var i = 0; i < 200; i++) {
        await live(s, 1);
        if (engine.fileBytes > most && i > 8) most = engine.fileBytes;
      }
      expect(most, lessThanOrEqualTo(100 * mb));
      expect(notices.where((n) => n == LiveShiftNotice.rotated).length,
          lessThanOrEqualTo(4), reason: 'insistir no repite el aviso');
      await s.dispose();
    });

    test('un bajón pasajero de lo libre acorta el tope; al pasar, vuelve',
        () async {
      free = {usbDir.path: 58 * gb};
      final s = onUsb(budget: 10 * gb);
      await s.applyOptions();
      await live(s, 20);
      expect(s.trimmer.budgetBytes, 10 * gb);
      free = {usbDir.path: 200 * mb};
      engine.fileBytes = 2 * gb;
      await live(s, 16);
      expect(s.exhausted, isFalse);
      expect(s.trimmer.budgetBytes, lessThan(3 * gb));
      free = {usbDir.path: 58 * gb};
      await live(s, 16);
      expect(s.trimmer.budgetBytes, 10 * gb);
      await s.dispose();
    });

    test('el máximo por archivo aprendido no corta lo que se está viendo: en '
        'pausa se deja de recibir y se rota al volver al directo', () async {
      LiveShiftSession.fileLimitFloor = 20 * mb;
      final s = onUsb(budget: 10 * gb);
      await s.applyOptions();
      await live(s, 30);
      engine.props['pause'] = 'yes';
      engine.writeFails = true;
      await live(s, 20);
      expect(LiveStore.fileLimit(s.volume), 30 * mb);
      expect(engine.reopened, 0, reason: 'no se tira lo que está en pausa');
      expect(engine.props['cache-secs'], '1');
      expect(s.exhausted, isFalse);
      await s.dispose();
    });

    test('lo aprendido caduca: no se arrastra hasta desenchufar', () async {
      var at = DateTime(2027, 1, 1, 21);
      LiveStore.clock = () => at;
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      LiveStore.limitProbeOverride = (_) async => false;
      LiveStore.learnFileLimit('1A2B-3C4D', 700 * mb);
      await LiveStore.scan();
      expect(LiveStore.fileLimit(usb()), 700 * mb);
      at = at.add(LiveStore.learnedFor + const Duration(minutes: 1));
      await LiveStore.scan();
      expect(LiveStore.fileLimit(usb()), isNull);
    });
  });

  group('el volumen se va con un canal abierto', () {
    Future<void> expectLost(LiveShiftSession s) async {
      expect(s.exhausted, isTrue);
      expect(s.inMemory, isTrue);
      expect(notices, [LiveShiftNotice.storageLost]);
      expect(engine.reopened, greaterThanOrEqualTo(1));
      expect(engine.props['cache-on-disk'], 'no');
      expect(LiveStore.failed('1A2B-3C4D'), isTrue);
      expect(LiveStore.status.value!.kind, StoreKind.memory);
      expect(LiveStore.status.value!.why, StoreWhy.usbFailed);
      // El canal sigue: en memoria se puede retroceder lo último.
      await live(s, 20);
      expect(s.state.value?.inMemory, isTrue);
      expect(liveShiftLimit.value, isNull,
          reason: 'no es falta de sitio en el aparato');
    }

    test('la escritura falla (EIO): el archivo no crece y el canal sigue, en '
        'memoria', () async {
      final s = onUsb(budget: 10 * gb);
      await s.applyOptions();
      await live(s, 30);
      engine.writeFails = true;
      await live(s, 12);
      await expectLost(s);
      await s.dispose();
    });

    test('la carpeta desaparece (se sacó el USB)', () async {
      final s = onUsb(budget: 10 * gb);
      await s.applyOptions();
      await live(s, 10);
      Directory('${usbDir.path}/1A2B-3C4D').deleteSync(recursive: true);
      await live(s, 4);
      await expectLost(s);
      await s.dispose();
    });

    test('Android avisa de que va a desmontar (SIGINT): se suelta el '
        'archivo en el acto', () async {
      final s = onUsb(budget: 10 * gb);
      await s.applyOptions();
      await live(s, 10);
      LiveStore.debugEject();
      await Future<void>.delayed(Duration.zero);
      expect(engine.reopened, 1);
      await expectLost(s);
      await s.dispose();
      // Cerrada la sesión, ya no atiende.
      LiveStore.debugEject();
    });

    test('expulsado y vuelto a montar sin que nadie mirase entre medias: no '
        'se toca mientras Android desmonta, y a los 30 s ya se usa', () async {
      var at = DateTime(2027, 1, 1, 21);
      LiveStore.clock = () => at;
      LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
      free = {usbDir.path: 58 * gb};
      final s = onUsb(budget: 10 * gb);
      await s.applyOptions();
      await live(s, 10);
      File('${s.directory!.path}/mpv-cache-x.dat').writeAsBytesSync([1, 2, 3]);
      LiveStore.debugEject();
      await Future<void>.delayed(Duration.zero);
      expect(s.exhausted, isTrue);
      // El volumen sigue montado unos segundos: no se vuelve a abrir nada en él.
      at = at.add(const Duration(seconds: 10));
      final soon = (await open())!;
      expect(soon.volume, isNull);
      await soon.dispose();
      // Y su archivo, que mpv ya soltó, se borra si aún se puede.
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      expect(s.directory!.listSync().whereType<File>(), isEmpty);
      await s.dispose();
      at = at.add(const Duration(seconds: 25));
      final later = (await open())!;
      expect(later.volume!.id, '1A2B-3C4D');
      await later.dispose();
      expect(notices, [LiveShiftNotice.storageLost]);
    });

    test('el motor deja de contestar (parado escribiendo en el USB): se deja '
        'dicho que siga sin él', () async {
      final s = onUsb(budget: 10 * gb);
      await s.applyOptions();
      await live(s, 10);
      engine.hung = true;
      for (var i = 0; i < LiveShiftSession.stuckSeconds + 2; i++) {
        now = now.add(const Duration(seconds: 1));
        unawaited(s.tick());
        await Future<void>.delayed(Duration.zero);
      }
      expect(s.exhausted, isTrue);
      expect(notices, [LiveShiftNotice.storageLost]);
      expect(engine.reopened, 1);
      expect(engine.props['cache-on-disk'], 'no');
      expect(LiveStore.failed('1A2B-3C4D'), isTrue);
      await s.dispose();
    });

    LiveShiftSession onInternal() {
      final dir = Directory('${internal.path}/s1')..createSync();
      return LiveShiftSession(
        engine: engine,
        minutes: 15,
        directory: dir,
        budgetBytes: 10 * gb,
        clock: () => now,
        freeSpace: freeOf,
        punch: (_, __, ___) async => true,
        onNotice: notices.add,
      );
    }

    test('en la memoria de la app no se toma un parón del motor por un '
        'fallo del volumen', () async {
      final s = onInternal();
      await s.applyOptions();
      await live(s, 10);
      engine.hung = true;
      for (var i = 0; i < 20; i++) {
        unawaited(s.tick());
        await Future<void>.delayed(Duration.zero);
      }
      expect(s.exhausted, isFalse);
      expect(notices, isEmpty);
      await s.dispose();
    });

    test('un USB adoptado que deja de escribir (EIO): el canal sigue en '
        'memoria y la interna queda marcada', () async {
      final s = onInternal();
      await s.applyOptions();
      await live(s, 30);
      engine.writeFails = true;
      await live(s, 12);
      expect(s.exhausted, isTrue);
      expect(notices, [LiveShiftNotice.storageLost]);
      expect(LiveStore.failed(StoreVolume.internalId), isTrue);
      expect(LiveStore.status.value!.why, StoreWhy.failed);
      await s.dispose();
      // El siguiente canal no lo reintenta: en memoria.
      final next = (await open())!;
      expect(next.inMemory, isTrue);
      await next.dispose();
    });

    test('el USB se llena por otra cosa: sin el mínimo, el canal sigue en '
        'memoria', () async {
      free = {usbDir.path: 58 * gb};
      final s = onUsb(budget: 10 * gb);
      await s.applyOptions();
      await live(s, 20);
      // Quedan 100 MB libres: por debajo del margen del USB (256 MB).
      free = {usbDir.path: 100 * mb};
      await live(s, 20);
      expect(s.exhausted, isTrue);
      expect(engine.props['cache-on-disk'], 'no');
      expect(notices, [LiveShiftNotice.noSpace]);
      await s.dispose();
    });
  });

  group('caudal de escritura', () {
    test('se apunta cada minuto y al cerrar el canal lo que de verdad crece '
        'el archivo (1 MiB/s en el motor de pruebas); no decide nada',
        () async {
      final lines = <String>[];
      final print = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) => lines.add(m ?? '');
      try {
        final s = onUsb(budget: 10 * gb);
        await s.applyOptions();
        await live(s, 61);
        expect(lines.where((l) => l.contains('caudal_mb_s=')), hasLength(1),
            reason: '$lines');
        await live(s, 20);
        await s.dispose();
      } finally {
        debugPrint = print;
      }
      final rates = lines.where((l) => l.contains('caudal_mb_s=')).toList();
      expect(rates, hasLength(2), reason: '$lines');
      expect(
          rates[0],
          allOf(contains('almacen caudal_mb_s=1.00'),
              contains('recibido_s=60'), contains('ventana_s=60'),
              contains('sitio=usb')));
      expect(rates[1],
          allOf(contains('caudal_mb_s=1.00'), contains('ventana_s=20')));
      expect(engine.reopened, 0);
      expect(notices, isEmpty);
    });
  });
}
