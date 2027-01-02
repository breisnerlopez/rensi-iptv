// El retroceso en un USB extraíble, con el libmpv de verdad: un volumen que
// no devuelve trozos (FAT32, NTFS, exFAT) se acota empezando un archivo nuevo;
// uno que desaparece o deja de escribir a mitad no para el canal.
import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';
import 'package:rensi_iptv/playback/timeshift/live_store.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';

const gb = 1024 * 1024 * 1024;
const kb = 1024;

// Tope de tamaño de archivo del proceso (RLIMIT_FSIZE): pasado, `write`
// contesta «archivo demasiado grande», lo mismo que FAT32 a los 4 GB.
final class _Rlimit extends Struct {
  @Uint64()
  external int cur;
  @Uint64()
  external int max;
}

typedef _RlimC = Int32 Function(Int32, Pointer<_Rlimit>);
typedef _RlimD = int Function(int, Pointer<_Rlimit>);
typedef _SigC = IntPtr Function(Int32, IntPtr);
typedef _SigD = int Function(int, int);

/// Limita a [bytes] lo que puede medir un archivo escrito por este proceso
/// (null = como estaba). Devuelve el límite anterior.
int fileSizeLimit(int? bytes, {int? restore}) {
  final libc = DynamicLibrary.process();
  final get = libc.lookupFunction<_RlimC, _RlimD>('getrlimit');
  final set = libc.lookupFunction<_RlimC, _RlimD>('setrlimit');
  final signal = libc.lookupFunction<_SigC, _SigD>('signal');
  const fsize = 1, sigxfsz = 25, ignore = 1;
  // Sin esto, pasarse del tope mata el proceso en vez de dar un error.
  signal(sigxfsz, ignore);
  final r = calloc<_Rlimit>();
  try {
    get(fsize, r);
    final before = r.ref.cur;
    r.ref.cur = bytes ?? restore ?? r.ref.max;
    set(fsize, r);
    return before;
  } finally {
    calloc.free(r);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory internal;
  late Directory usbDir;
  late HttpServer server;
  late Player player;
  late Media media;
  final notices = <LiveShiftNotice>[];
  var reopened = 0;

  StoreVolume usb() => StoreVolume(
        id: '1A2B-3C4D',
        label: 'Pendrive',
        cachePath: '${usbDir.path}/cache',
        filesPath: '${usbDir.path}/files',
      );

  Future<void> wait(double s) =>
      Future<void>.delayed(Duration(milliseconds: (s * 1000).round()));

  setUp(() async {
    HttpOverrides.global = null;
    internal = Directory.systemTemp.createTempSync('usb_real_interna');
    usbDir = Directory.systemTemp.createTempSync('usb_real_usb');
    notices.clear();
    reopened = 0;
    LiveStore.debugReset();
    LiveShiftSession.directoryOverride = () async => internal;
    LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
    LiveStore.speedOverride = (_) async => 20.0 * 1024 * 1024;
    // FAT32: 4 GB por archivo.
    LiveStore.limitProbeOverride = (_) async => true;
    liveShiftLimit.value = null;

    // Un canal de 16 s a ritmo de emisión; cada conexión, desde el principio.
    final clip = File('test/fixtures/directo_16s.ts').readAsBytesSync();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      r.response.headers.contentType = ContentType('video', 'mp2t');
      r.response.bufferOutput = false;
      const parts = 160;
      final step = (clip.length / parts).ceil() ~/ 188 * 188 + 188;
      try {
        for (var at = 0; at < clip.length; at += step) {
          final end = at + step > clip.length ? clip.length : at + step;
          r.response.add(clip.sublist(at, end));
          await r.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        await Future<void>.delayed(const Duration(seconds: 30));
      } catch (_) {}
    });
    MediaKit.ensureInitialized();
    player = Player();
    final mpv = player.platform as NativePlayer;
    await mpv.setProperty('ao', 'null');
    await mpv.setProperty('vo', 'null');
    await mpv.setProperty('cache', 'yes');
    await mpv.setProperty('cache-on-disk', 'no');
    await mpv.setProperty('cache-pause', 'no');
    media = Media('http://127.0.0.1:${server.port}/c.ts');
  });

  tearDown(() async {
    await player.dispose();
    await server.close(force: true);
    await wait(0.5);
    LiveShiftSession.directoryOverride = null;
    LiveShiftSession.fileLimitFloor = gb;
    LiveStore.debugReset();
    for (final d in [internal, usbDir]) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
  });

  /// Abre el retroceso como el reproductor: el USB no devuelve trozos.
  Future<LiveShiftSession> open() async {
    final session = (await LiveShiftSession.open(
      engine: MpvLiveShiftEngine(player, onReopen: () {
        reopened++;
        unawaited(player.open(media, play: true));
      }),
      minutes: 15,
      pref: StorePref.auto,
      freeSpace: (_) async => 58 * gb,
      canPunch: (root) async => root.path.startsWith(internal.path),
      onNotice: notices.add,
    ))!;
    await session.applyOptions();
    return session;
  }

  List<File> filesOf(Directory d) => d.existsSync()
      ? d.listSync(recursive: true).whereType<File>().toList()
      : const [];
  int bytesOf(Directory d) {
    var n = 0;
    for (final f in filesOf(d)) {
      try {
        n += f.lengthSync();
      } catch (_) {}
    }
    return n;
  }

  Future<double> position() async =>
      double.tryParse(await MpvProperties.read(player, 'time-pos')) ?? -1;

  test('USB FAT32 (sin trozos): el archivo va al USB, se acota empezando uno '
      'nuevo al llegar al tope y nunca se pasa de él', () async {
    final session = await open();
    expect(session.volume!.id, '1A2B-3C4D');
    expect(session.holes, isFalse);
    // El tope de verdad serían 3,5 GB (FAT32); el canal de prueba deja en el
    // archivo unos 2,6 KB/s, así que se baja para verlo en segundos.
    expect(session.trimmer.budgetBytes,
        inInclusiveRange(3500 * kb * kb, 3585 * kb * kb));
    const budget = 24 * kb;
    session.trimmer.budgetBytes = budget;
    await player.open(media, play: true);

    var most = 0;
    String? firstFile;
    for (var i = 0; i < 120 && reopened == 0; i++) {
      await wait(0.25);
      final n = bytesOf(session.directory!);
      if (n > most) most = n;
      final files = filesOf(session.directory!);
      if (files.isNotEmpty) firstFile ??= files.first.path;
    }
    expect(reopened, 1, reason: 'reinicio controlado al acercarse al tope');
    expect(notices, [LiveShiftNotice.rotated]);
    expect(firstFile, isNotNull);
    expect(firstFile, startsWith(usb().shiftRoot.path));
    expect(most, greaterThan(budget * 8 ~/ 10));
    expect(most, lessThanOrEqualTo(budget), reason: 'rota ANTES del tope');
    expect(filesOf(internal), isEmpty, reason: 'nada en la interna');

    // Tras el reinicio: un archivo NUEVO y pequeño; el viejo ya no ocupa.
    await wait(4);
    expect(session.exhausted, isFalse);
    expect(await MpvProperties.read(player, 'cache-on-disk'), 'yes');
    final now = filesOf(session.directory!);
    expect(now, hasLength(1));
    expect(bytesOf(session.directory!), lessThan(most));
    await wait(4);
    // Y se puede retroceder dentro del archivo nuevo.
    final s = session.state.value!;
    expect(s.inMemory, isFalse);
    expect(s.available.inSeconds, greaterThanOrEqualTo(2));
    final p0 = await position();
    await wait(2);
    expect(await position(), greaterThan(p0 + 1), reason: 'el canal sigue');

    await session.dispose();
    await player.stop();
    await wait(1);
    expect(filesOf(usbDir), isEmpty, reason: 'al cerrar no quedan restos');
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('el USB desaparece a mitad: el canal sigue viéndose, en memoria, con '
      'un solo aviso; al volver a ponerlo se usa en el siguiente canal',
      () async {
    final session = await open();
    await player.open(media, play: true);
    await wait(5);
    expect(filesOf(session.directory!), hasLength(1));
    expect(session.state.value, isNotNull);

    // Se saca el USB: su carpeta ya no está.
    usbDir.deleteSync(recursive: true);
    for (var i = 0; i < 40 && reopened == 0; i++) {
      await wait(0.25);
    }
    expect(session.exhausted, isTrue);
    expect(notices, [LiveShiftNotice.storageLost]);
    expect(reopened, 1);
    expect(LiveStore.failed('1A2B-3C4D'), isTrue);
    expect(LiveStore.status.value!.why, StoreWhy.usbFailed);

    // El canal se reabrió con la caché en memoria y la imagen avanza.
    await wait(5);
    expect(await MpvProperties.read(player, 'cache-on-disk'), 'no');
    final p0 = await position();
    await wait(3);
    expect(await position(), greaterThan(p0 + 1.5));
    expect(session.state.value?.inMemory, isTrue);
    expect(reopened, 1, reason: 'una sola reapertura');
    expect(usbDir.existsSync(), isFalse, reason: 'no se recrea nada');
    expect(filesOf(internal), isEmpty);
    await session.dispose();

    // Siguiente canal sin el USB: la memoria de la app.
    LiveStore.scanOverride = () async => const StoreScan();
    final second = await open();
    expect(second.volume, isNull);
    expect(second.directory!.path, startsWith(internal.path));
    await second.dispose();

    // Se vuelve a enchufar: el siguiente canal ya escribe en él.
    usbDir.createSync();
    LiveStore.scanOverride = () async => StoreScan(usb: [usb()]);
    final third = await open();
    expect(third.volume!.id, '1A2B-3C4D');
    await third.dispose();
    expect(notices, [LiveShiftNotice.storageLost]);
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('la escritura empieza a fallar (como EIO o el USB lleno): mpv sigue '
      'con la imagen, se nota porque el archivo no crece y se deja el USB',
      () async {
    final session = await open();
    await player.open(media, play: true);
    for (var i = 0; i < 120 && filesOf(session.directory!).isEmpty; i++) {
      await wait(0.25);
    }
    expect(filesOf(session.directory!), hasLength(1));
    // Desde ahora, ningún archivo de este proceso puede pasar de 10 KB.
    final before = fileSizeLimit(10 * kb);
    addTearDown(() => fileSizeLimit(null, restore: before));
    for (var i = 0; i < 80 && reopened == 0; i++) {
      await wait(0.25);
    }
    final size = bytesOf(session.directory!);
    fileSizeLimit(null, restore: before);
    expect(session.exhausted, isTrue,
        reason: 'el archivo dejó de crecer con el canal recibiendo');
    expect(size, lessThan(24 * kb), reason: 'mpv dejó de escribir');
    expect(notices, [LiveShiftNotice.storageLost]);
    expect(reopened, 1);
    await wait(4);
    expect(await MpvProperties.read(player, 'cache-on-disk'), 'no');
    final p0 = await position();
    await wait(2);
    expect(await position(), greaterThan(p0 + 1), reason: 'el canal sigue');
    await session.dispose();
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('el archivo llega al máximo del sistema de archivos (lo que pasa en '
      'FAT32 a los 4 GB): se aprende el máximo y se empieza otro archivo',
      () async {
    // Aquí el «máximo» son 12 KB y se da por límite de archivo desde 6 KB.
    LiveShiftSession.fileLimitFloor = 6 * kb;
    LiveStore.limitProbeOverride = (_) async => false; // no se sabía
    final session = await open();
    await player.open(media, play: true);
    for (var i = 0; i < 120 && filesOf(session.directory!).isEmpty; i++) {
      await wait(0.25);
    }
    // El archivo de ANTES de rotar: el nuevo tiene que ser otro.
    Set<String> cacheFiles() => {
          for (final f in filesOf(session.directory!))
            if (!f.path.endsWith('.viva')) f.path,
        };
    final old = cacheFiles();
    expect(old, hasLength(1));
    final before = fileSizeLimit(12 * kb);
    addTearDown(() => fileSizeLimit(null, restore: before));
    for (var i = 0; i < 80 && reopened == 0; i++) {
      await wait(0.25);
    }
    fileSizeLimit(null, restore: before);
    expect(reopened, 1);
    expect(session.exhausted, isFalse, reason: 'el USB se sigue usando');
    expect(notices, [LiveShiftNotice.rotated]);
    expect(LiveStore.fileLimit(session.volume), inInclusiveRange(6 * kb, 24 * kb));
    expect(LiveStore.failed('1A2B-3C4D'), isFalse);
    // El archivo nuevo aparece en cuanto el canal vuelve a recibir. Es OTRO
    // archivo: al pedir la reapertura el viejo aún está, y entre que mpv lo
    // borra y crea el nuevo la carpeta pasa un momento vacía (contar «un
    // archivo» sin mirar cuál daba por nuevo al viejo y fallaba a ratos).
    final oldAtReopen = cacheFiles().intersection(old).isNotEmpty;
    var emptyFor = 0;
    // Lo que miraba antes la prueba: «hay UN archivo», fuese cual fuese.
    var oneButNotCache = 0;
    String? fresh;
    for (var i = 0; i < 160 && fresh == null; i++) {
      final now = cacheFiles();
      if (now.isEmpty) emptyFor++;
      if (now.isEmpty && filesOf(session.directory!).length == 1) {
        oneButNotCache++; // la sonda de escritura (`.viva`), no la caché
      }
      fresh = now.difference(old).firstOrNull;
      if (fresh == null) await wait(0.25);
    }
    // ignore: avoid_print
    print('ROTACION viejo_al_reabrir=$oldAtReopen vacia_x250ms=$emptyFor '
        'solo_sonda_x250ms=$oneButNotCache nuevo=${fresh != null}');
    expect(fresh, isNotNull, reason: 'tras rotar se sigue guardando en disco');
    expect(await MpvProperties.read(player, 'cache-on-disk'), 'yes');
    await wait(2);
    expect(File(fresh!).existsSync(), isTrue);
    expect(File(fresh).lengthSync(), greaterThan(0));
    expect(cacheFiles().intersection(old), isEmpty, reason: 'el viejo se fue');
    await session.dispose();
  }, timeout: const Timeout(Duration(seconds: 90)));
}
