// La sesión del retroceso contra un motor de mentira: un canal de 1 MB/s.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_buffer.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';

const gb = 1024 * 1024 * 1024;
const mb = 1024 * 1024;

class FakeEngine implements LiveShiftEngine {
  final props = <String, String>{
    'cache-on-disk': 'no',
    'demuxer-max-bytes': '134217728',
    'demuxer-max-back-bytes': '33554432',
    'cache-secs': '3600.000000',
    'demuxer-cache-dir': '',
    'demuxer-cache-unlink-files': 'immediate',
    'pause': 'no',
  };
  final log = <String>[];

  /// Segundos de emisión recibidos y posición de la imagen.
  double end = 0;
  double pos = 0;
  double start = 0;
  int fileBytes = 0;
  int reopened = 0;
  void Function()? onReopen;

  /// Como mpv: dónde guarda se decide AL ABRIR el canal, no al cambiar la
  /// opción. null = aún no se ha abierto.
  bool? onDisk;

  /// Había otra reapertura en curso: la pedida no hace nada.
  bool discardReopen = false;

  void advance(int seconds) {
    end += seconds;
    onDisk ??= props['cache-on-disk'] == 'yes';
    if (onDisk!) fileBytes += seconds * mb;
    if (props['pause'] != 'yes') pos += seconds;
  }

  @override
  Future<String> option(String name) async => switch (name) {
        'time-pos' => '$pos',
        'demuxer-cache-state' => '{"cache-end":$end,"total-bytes":${(end - start) * 20000 ~/ 1},'
            '${onDisk == true ? '"file-cache-bytes":$fileBytes,' : ''}'
            '"seekable-ranges":[{"start":$start,"end":$end}]}',
        _ => props[name] ?? '',
      };

  @override
  Future<void> setOption(String name, String value) async {
    props[name] = value;
    log.add('$name=$value');
  }

  @override
  Future<void> seek(double seconds) async {
    log.add('seek ${seconds.toStringAsFixed(1)}');
    pos = seconds;
  }

  @override
  Future<void> play() async {
    log.add('play');
    props['pause'] = 'no';
  }

  @override
  void reopen() {
    reopened++;
    log.add('reopen');
    onReopen?.call();
    if (discardReopen) return;
    onDisk = props['cache-on-disk'] == 'yes';
    fileBytes = 0;
    end = 0;
    pos = 0;
    start = 0;
    fileBytes = 0;
  }
}

void main() {
  // Estas pruebas parten del colchón de 15 s elegido a mano (la caché de
  // antes del ajuste); de fábrica son 60.
  setUp(() => LiveBuffer.cacheOptions(seconds: 15));

  late Directory dir;
  late FakeEngine engine;
  late DateTime now;
  final punched = <(int, int)>[];
  final notices = <LiveShiftNotice>[];
  var punchWorks = true;
  int? free = 50 * gb;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('retroceso');
    engine = FakeEngine();
    now = DateTime(2027, 1, 1, 21);
    punched.clear();
    notices.clear();
    punchWorks = true;
    free = 50 * gb;
    LiveShiftSession.directoryOverride = () async => dir;
    liveShiftLimit.value = null;
  });
  tearDown(() {
    LiveShiftSession.directoryOverride = null;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  LiveShiftSession make({int minutes = 15, int budget = 10 * gb}) {
    File('${dir.path}/mpv-cache-x.dat').writeAsBytesSync([0]);
    return LiveShiftSession(
      engine: engine,
      minutes: minutes,
      directory: dir,
      budgetBytes: budget,
      clock: () => now,
      freeSpace: (_) async => free,
      punch: (path, offset, length) async {
        punched.add((offset, length));
        return punchWorks;
      },
      onNotice: notices.add,
    );
  }

  /// [seconds] de emisión, un paso del vigilante por segundo.
  Future<void> live(LiveShiftSession s, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      engine.advance(1);
      now = now.add(const Duration(seconds: 1));
      await s.tick();
    }
  }

  test('sin sitio: se abre en memoria (lo último), lo dice y no deja nada en disco',
      () async {
    final s = (await LiveShiftSession.open(
      engine: engine,
      minutes: 30,
      freeSpace: (_) async => gb + 20 * mb,
      onNotice: notices.add,
    ))!;
    expect(s.inMemory, isTrue);
    expect(s.directory, isNull);
    expect(notices, [LiveShiftNotice.noSpace]);
    expect(liveShiftLimit.value, LiveShiftLimit.noSpace);
    expect(engine.log, isEmpty); // el motor, intacto hasta abrir el canal
    await s.applyOptions();
    // Nada a disco, y la caché de siempre: solo se puede saltar dentro de
    // lo que el motor ya guardaba de lo visto.
    expect(engine.props['cache-on-disk'], 'no');
    expect(engine.props['demuxer-max-bytes'], '134217728');
    expect(engine.props['demuxer-max-back-bytes'], '33554432');
    expect(engine.log, ['demuxer-seekable-cache=yes']);
    expect(dir.listSync(), isEmpty);
    await s.dispose();
  });

  test('en memoria: se retrocede lo que el motor tiene, con tope de 90 s, y '
      'no aguanta una pausa', () async {
    final s = LiveShiftSession.memory(
        engine: engine, minutes: 15, clock: () => now, onNotice: notices.add);
    await s.applyOptions();
    engine.end = 3;
    for (var i = 0; i < 40; i++) {
      engine.advance(1);
      now = now.add(const Duration(seconds: 1));
      await s.tick();
    }
    var v = s.state.value!;
    expect(v.inMemory, isTrue);
    expect(v.canPause, isFalse);
    expect(v.atLive, isTrue);
    expect(v.available.inSeconds, inInclusiveRange(34, 40));
    await s.seekBehind(const Duration(seconds: 20));
    expect(engine.log.last, startsWith('seek '));
    expect(s.state.value!.behind, const Duration(seconds: 20));
    expect(s.state.value!.inMemory, isTrue);
    // Mucho rato: el tope es 90 s aunque el motor diga tener más.
    for (var i = 0; i < 200; i++) {
      engine.advance(1);
      now = now.add(const Duration(seconds: 1));
      await s.tick();
    }
    v = s.state.value!;
    expect(v.available, liveShiftMemoryWindow);
    expect(v.window, liveShiftMemoryWindow);
    expect(dir.listSync(), isEmpty);
    expect(notices, isEmpty);
    await s.dispose();
  });

  test('con colchón de 30 s, en memoria se guarda algo de lo visto y se '
      'sigue recibiendo al ir por detrás', () async {
    LiveBuffer.cacheOptions(seconds: 30);
    addTearDown(() => LiveBuffer.cacheOptions(seconds: 15));
    final s = LiveShiftSession.memory(engine: engine, minutes: 15);
    await s.applyOptions();
    expect(engine.props['demuxer-max-back-bytes'], '16MiB');
    expect(engine.props['cache-secs'], '${30 + 5 + 90}');
    expect(engine.props['cache-on-disk'], 'no');
    await s.dispose();
  });

  test('el almacenamiento no sabe devolver trozos: en memoria desde el '
      'principio, sin aviso y sin reabrir nunca', () async {
    final s = (await LiveShiftSession.open(
      engine: engine,
      minutes: 15,
      freeSpace: (_) async => 20 * gb,
      canPunch: (_) async => false,
      onNotice: notices.add,
    ))!;
    expect(s.inMemory, isTrue);
    expect(notices, isEmpty);
    expect(liveShiftLimit.value, LiveShiftLimit.noPunch);
    expect(dir.listSync(), isEmpty);
    await s.dispose();
  });

  test('tope adaptado: nunca más de una cuarta parte de lo libre', () async {
    final s = (await LiveShiftSession.open(
        engine: engine, minutes: 60, freeSpace: (_) async => 4 * gb))!;
    expect(s.inMemory, isFalse);
    expect(s.trimmer.budgetBytes, gb);
    expect(liveShiftLimit.value, isNull);
    await s.dispose();
  });

  // El peor caso del ajuste encendido para todos: llenar el almacenamiento.
  // Un «disco» de mentira: lo libre baja con lo que haya en la carpeta.
  int used() => dir
      .listSync(recursive: true)
      .whereType<File>()
      .fold(0, (a, f) => a + f.lengthSync());

  test('varios cierres a la fuerza seguidos: los restos no se acumulan ni '
      'descuentan sitio', () async {
    const disk = 3 * gb;
    Future<int?> room(String _) async => disk - used();
    for (var kill = 0; kill < 5; kill++) {
      final s = (await LiveShiftSession.open(
          engine: FakeEngine(), minutes: 60, freeSpace: room))!;
      expect(s.inMemory, isFalse, reason: 'cierre $kill');
      // Lo libre se mide con los restos ya barridos: siempre el mismo tope.
      expect(s.trimmer.budgetBytes, disk ~/ 4);
      expect(dir.listSync().length, 1);
      // mpv llevaba escrito esto cuando mataron la app: nadie lo borra.
      final f = File('${s.directory!.path}/mpv-cache-$kill.dat')
          .openSync(mode: FileMode.write);
      f.truncateSync(600 * mb);
      f.closeSync();
      LiveShiftSession.debugForgetLive(); // proceso nuevo
    }
    expect(used(), 600 * mb);
    // Al arrancar, con el ajuste encendido o apagado, se barre.
    await LiveShiftSession.startUp(minutes: 0, freeSpace: room);
    expect(dir.listSync(), isEmpty);
  });

  test('arranque con restos que llenan el aparato: se barren ANTES de medir',
      () async {
    const disk = 2 * gb;
    final old = Directory('${dir.path}/s999_0')..createSync();
    final f = File('${old.path}/mpv-cache-viejo.dat')
        .openSync(mode: FileMode.write);
    f.truncateSync(1500 * mb);
    f.closeSync();
    liveShiftLimit.value = LiveShiftLimit.noSpace;
    await LiveShiftSession.startUp(
        minutes: 15, freeSpace: (_) async => disk - used());
    expect(dir.listSync(), isEmpty);
    expect(liveShiftLimit.value, isNull);
    // Y si de verdad no cabe, queda dicho para Ajustes sin abrir un canal.
    await LiveShiftSession.startUp(minutes: 15, freeSpace: (_) async => gb);
    expect(liveShiftLimit.value, LiveShiftLimit.noSpace);
  });

  test('cambio de nivel con un canal abierto: el abierto sigue con su tope y '
      'el nuevo cuenta lo que ya ocupa el otro', () async {
    const disk = 6 * gb;
    Future<int?> room(String _) async => disk - used();
    final old = (await LiveShiftSession.open(
        engine: FakeEngine(), minutes: 60, freeSpace: room))!;
    expect(old.trimmer.budgetBytes, disk ~/ 4);
    final f = File('${old.directory!.path}/mpv-cache-a.dat')
        .openSync(mode: FileMode.write);
    f.truncateSync(old.trimmer.budgetBytes);
    f.closeSync();
    // Se baja a 15 min y se abre otro reproductor sin cerrar el primero.
    final next = (await LiveShiftSession.open(
        engine: FakeEngine(), minutes: 15, freeSpace: room))!;
    expect(next.trimmer.budgetBytes, (disk - disk ~/ 4) ~/ 4);
    // Entre los dos, lejos del último GB.
    expect(old.trimmer.budgetBytes + next.trimmer.budgetBytes,
        lessThan(disk - gb));
    await old.dispose();
    expect(dir.listSync().map((e) => e.path), [next.directory!.path]);
    await next.dispose();
    expect(dir.listSync(), isEmpty);
  });

  test('abrir barre lo que dejó un cierre brusco; cerrar quita lo suyo',
      () async {
    File('${dir.path}/mpv-cache-viejo.dat').writeAsBytesSync(List.filled(64, 1));
    Directory('${dir.path}/s1_9').createSync();
    final s = await LiveShiftSession.open(
        engine: engine, minutes: 15, freeSpace: (_) async => 20 * gb);
    expect(dir.listSync().map((f) => f.path), [s!.directory!.path]);
    await s.dispose();
    expect(dir.listSync(), isEmpty);
  });

  test('dos reproductores a la vez: cada uno su carpeta, y no se barren',
      () async {
    final a = (await LiveShiftSession.open(
        engine: engine, minutes: 15, freeSpace: (_) async => 20 * gb))!;
    File('${a.directory!.path}/mpv-cache-a.dat').writeAsBytesSync([1, 2, 3]);
    final b = (await LiveShiftSession.open(
        engine: FakeEngine(), minutes: 15, freeSpace: (_) async => 20 * gb))!;
    expect(b.directory!.path, isNot(a.directory!.path));
    expect(File('${a.directory!.path}/mpv-cache-a.dat').existsSync(), isTrue);
    await b.dispose();
    expect(File('${a.directory!.path}/mpv-cache-a.dat').existsSync(), isTrue);
    await a.dispose();
    expect(dir.listSync(), isEmpty);
  });

  test('sin sitio al abrir: no deja carpeta', () async {
    await LiveShiftSession.open(
        engine: engine, minutes: 15, freeSpace: (_) async => gb);
    expect(dir.listSync(), isEmpty);
  });

  test('pone la caché en disco, en su carpeta, y recibe toda la ventana',
      () async {
    final s = make(minutes: 30);
    await s.applyOptions();
    expect(engine.props['cache-on-disk'], 'yes');
    expect(engine.props['demuxer-cache-dir'], dir.path);
    expect(engine.props['demuxer-cache-unlink-files'], 'whendone');
    expect(engine.props['cache-secs'], '${30 * 60 + 60}');
    await s.dispose();
  });

  test('en directo: cero de retraso y lo disponible crece con el reloj',
      () async {
    final s = make();
    await s.applyOptions();
    engine.end = 3; // el motor lleva 3 s por delante de la imagen
    await live(s, 120);
    final v = s.state.value!;
    expect(v.atLive, isTrue);
    expect(v.behind, Duration.zero);
    expect(v.available.inSeconds, inInclusiveRange(110, 120));
    expect(punched, isEmpty);
    await s.dispose();
  });

  test('retroceder, volver al borde y no pasar de lo guardado', () async {
    final s = make();
    await s.applyOptions();
    engine.end = 3;
    await live(s, 300);
    await s.seekBehind(const Duration(seconds: 60));
    expect(engine.log.last, 'seek 240.0'); // 303 − 3 − 60
    expect(s.state.value!.behind, const Duration(seconds: 60));
    await live(s, 5);
    expect(s.state.value!.behind.inSeconds, inInclusiveRange(59, 61));
    expect(s.state.value!.atLive, isFalse);

    await s.seekBehind(const Duration(hours: 2));
    final seek = double.parse(engine.log.last.split(' ').last);
    expect(seek, greaterThanOrEqualTo(0));
    expect(s.state.value!.behind, s.state.value!.available);

    await s.goLive();
    expect(engine.log.last, 'play');
    await live(s, 5);
    expect(s.state.value!.atLive, isTrue);
    await s.dispose();
  });

  test('pausar: el retraso crece y al reanudar sigue donde estaba', () async {
    final s = make();
    await s.applyOptions();
    engine.end = 3;
    await live(s, 60);
    engine.props['pause'] = 'yes';
    await live(s, 90);
    expect(s.state.value!.behind.inSeconds, inInclusiveRange(88, 91));
    engine.props['pause'] = 'no';
    await live(s, 30);
    expect(s.state.value!.behind.inSeconds, inInclusiveRange(88, 91));
    expect(engine.log.where((l) => l.startsWith('seek')), isEmpty);
    await s.dispose();
  });

  test('pausa más larga que la ventana: avisa una vez y NO se reanuda sola',
      () async {
    final s = make();
    await s.applyOptions();
    // mpv deja de recibir solo al llenar la ventana.
    expect(engine.props['cache-secs'], '${15 * 60 + 60}');
    engine.end = 3;
    await live(s, 30);
    engine.props['pause'] = 'yes';
    await live(s, 15 * 60 + 30);
    expect(engine.props['pause'], 'yes');
    expect(engine.log, isNot(contains('play')));
    expect(notices, [LiveShiftNotice.pauseLimit]);
    await s.dispose();
  });

  test('en pausa y sin sitio: deja de recibir, y al seguir vuelve a recibir',
      () async {
    final s = make(budget: 200 * mb);
    await s.applyOptions();
    engine.end = 3;
    await live(s, 30);
    engine.props['pause'] = 'yes';
    await live(s, 300);
    expect(engine.props['cache-secs'], '1');
    expect(engine.reopened, 0);
    expect(notices, [LiveShiftNotice.pauseLimit]);
    engine.props['pause'] = 'no';
    await live(s, 2);
    expect(engine.props['cache-secs'], '${15 * 60 + 60}');
    await s.dispose();
  });

  test('pasada la ventana libera el principio del archivo', () async {
    final s = make();
    await s.applyOptions();
    engine.end = 3;
    await live(s, 20 * 60);
    expect(punched, isNotEmpty);
    // Cada liberación sigue donde acabó la anterior, sin repetir desde cero.
    var end = 0;
    for (final (offset, length) in punched) {
      expect(offset, end);
      end = offset + length;
    }
    // Queda la ventana (900 s) más la holgura, a 1 MB/s.
    expect(20 * 60 * mb - end, inInclusiveRange(940 * mb, 955 * mb));
    expect(s.trimmer.liveBytes, lessThan(960 * mb));
    expect(s.state.value!.available, const Duration(minutes: 15));
    expect(engine.reopened, 0);
    await s.dispose();
  });

  test('plan B: si no se puede liberar, al llegar al tope empieza de nuevo',
      () async {
    punchWorks = false;
    final s = make(budget: 1200 * mb);
    await s.applyOptions();
    engine.end = 3;
    await live(s, 17 * 60);
    expect(s.trimmer.canFree, isFalse);
    expect(engine.reopened, 0);
    await live(s, 3 * 60 + 2);
    expect(engine.reopened, 1);
    expect(notices, contains(LiveShiftNotice.restarted));
    // Y vuelve a contar desde cero.
    await live(s, 30);
    expect(s.state.value!.available.inSeconds, lessThan(40));
    expect(s.trimmer.liveBytes, lessThan(45 * mb));
    await s.dispose();
  });

  test('el aparato se queda sin sitio: caché a memoria ANTES de reabrir, y el archivo se borra',
      () async {
    final s = make();
    await s.applyOptions();
    engine.end = 3;
    await live(s, 60);
    final file = File('${dir.path}/mpv-cache-x.dat');
    // Al reabrir, mpv abre según lo que tenga puesto EN ESE MOMENTO.
    String? atReopen;
    engine.onReopen = () => atReopen = engine.props['cache-on-disk'];
    free = 200 * mb; // otra cosa llenó la memoria
    await live(s, 20);
    expect(s.exhausted, isTrue);
    // Lo guardado en disco ya no se enseña: como mucho, lo de memoria.
    expect(s.state.value?.inMemory ?? true, isTrue);
    expect(notices, [LiveShiftNotice.noSpace]);
    expect(engine.reopened, 1);
    expect(atReopen, 'no');
    // Lo del directo sin retroceso (LiveBuffer), con el tope del plano.
    expect(engine.props['demuxer-max-bytes'], '96MiB');
    expect(engine.props['demuxer-max-back-bytes'], '32MiB');
    expect(liveShiftLimit.value, LiveShiftLimit.noSpace);
    // Sigue vigilando: el archivo que quedara se borra.
    await live(s, 5);
    expect(file.existsSync(), isFalse);
    expect(engine.reopened, 1);
    // Y el canal sigue con lo que el motor tiene en memoria.
    engine.end += 3;
    await live(s, 30);
    final v = s.state.value!;
    expect(v.inMemory, isTrue);
    expect(v.available.inSeconds, inInclusiveRange(20, 40));
    expect(engine.props['demuxer-seekable-cache'], 'yes');
    expect(engine.reopened, 1);
    await s.dispose();
  });

  test('sin sitio y la reapertura se descartó: insiste aunque el archivo ya esté borrado',
      () async {
    final s = make();
    await s.applyOptions();
    engine.end = 3;
    await live(s, 60);
    final file = File('${dir.path}/mpv-cache-x.dat');
    // Había otra reapertura en curso: esta no hace nada, y el motor sigue con
    // su archivo de caché (file-cache-bytes > 0).
    engine.discardReopen = true;
    free = 200 * mb;
    await live(s, 20);
    expect(s.exhausted, isTrue);
    await live(s, 4);
    expect(file.existsSync(), isFalse, reason: 'el archivo ya se borró');
    // Sin archivo a la vista, mpv sigue escribiendo en el borrado: se insiste.
    final gone = engine.reopened;
    await live(s, 10);
    expect(engine.reopened, greaterThan(gone));
    // Por fin se reabre de verdad: deja de insistir.
    engine.discardReopen = false;
    await live(s, 8);
    expect(engine.onDisk, isFalse);
    final settled = engine.reopened;
    await live(s, 30);
    expect(engine.reopened, settled);
    await s.dispose();
  });

  test('agotado, si alguien repone la caché en disco: se quita y se reabre',
      () async {
    final s = make();
    await s.applyOptions();
    engine.end = 3;
    await live(s, 60);
    free = 200 * mb;
    await live(s, 30);
    expect(engine.reopened, 1);
    // Un canal nuevo abierto con la caché en disco repuesta por otro.
    engine.props['cache-on-disk'] = 'yes';
    engine.onDisk = true;
    await live(s, 2);
    expect(engine.props['cache-on-disk'], 'no');
    await live(s, 6);
    expect(engine.reopened, 2);
    expect(engine.onDisk, isFalse);
    await live(s, 20);
    expect(engine.reopened, 2);
    await s.dispose();
  });

  // El archivo se recorta por la hora a la que se escribió cada trozo; lo que
  // se ve se escribió «colchón» segundos antes. El extremo de la ventana tiene
  // que caer en lo que sigue en el archivo.
  for (final (buffer, lag) in [(60, 60.0), (60, 75.0), (15, 19.0), (30, 8.0)]) {
    test('colchón $buffer s, motor $lag s por delante: el punto más antiguo '
        'tras recortar sigue guardado', () async {
      LiveBuffer.cacheOptions(seconds: buffer);
      addTearDown(() => LiveBuffer.cacheOptions(seconds: 15));
      final s = make();
      await s.applyOptions();
      // La ráfaga inicial: el motor tiene [lag] s y la imagen empieza.
      engine.end = lag;
      engine.pos = 0;
      await live(s, 30 * 60);
      expect(punched, isNotEmpty);
      final freedUpTo = punched.last.$1 + punched.last.$2;
      final shift = s.state.value!;
      expect(shift.available, const Duration(minutes: 15),
          reason: 'la ventana se enseña entera');
      await s.seekBehind(shift.available);
      final pts = double.parse(
          engine.log.lastWhere((l) => l.startsWith('seek ')).substring(5));
      // En este canal de 1 MB/s, lo de PTS p se escribió en el byte (p−lag) MB.
      final offset = ((pts - lag) * mb).round();
      expect(offset, greaterThan(freedUpTo + 20 * mb),
          reason: 'con holgura para el desorden de audio y vídeo');
      // Y no se guarda de más: la holgura no pasa de colchón + 1 min.
      expect(offset - freedUpTo, lessThan((lag.round() + 60) * mb));
      await s.dispose();
    });
  }

  test('el salto nunca va antes de lo que el motor dice tener', () async {
    final s = make();
    await s.applyOptions();
    engine.end = 3;
    await live(s, 10 * 60);
    // El motor soltó por su cuenta lo más antiguo.
    engine.start = engine.end - 120;
    await live(s, 2);
    await s.seekBehind(const Duration(minutes: 9));
    final pts = double.parse(
        engine.log.lastWhere((l) => l.startsWith('seek ')).substring(5));
    expect(pts, greaterThanOrEqualTo(engine.start + 1));
    await s.dispose();
  });

  test('si otro pisa el tope del índice (plano de vídeo: 96 MiB), se repone',
      () async {
    final s = make();
    await s.applyOptions();
    final mine = engine.props['demuxer-max-bytes'];
    engine.end = 3;
    await live(s, 5);
    engine.props['demuxer-max-bytes'] = '96MiB';
    await live(s, 21);
    expect(engine.props['demuxer-max-bytes'], isNot('96MiB'));
    expect(int.parse(engine.props['demuxer-max-bytes']!),
        lessThanOrEqualTo(int.parse(mine!)));
    await s.dispose();
  });

  test('cambio de canal (archivo nuevo): lo guardado empieza de cero', () async {
    final s = make();
    await s.applyOptions();
    engine.end = 3;
    await live(s, 200);
    engine
      ..end = 5000
      ..pos = 4998
      ..start = 4998
      ..fileBytes = 0;
    await live(s, 10);
    expect(s.state.value!.available.inSeconds, lessThan(12));
    expect(s.state.value!.atLive, isTrue);
    await s.dispose();
  });

  test('la emisión reinicia sus tiempos en el MISMO archivo: se sigue liberando',
      () async {
    final s = make();
    await s.applyOptions();
    engine.end = 3;
    await live(s, 17 * 60);
    final before = s.trimmer.liveBytes;
    // Reconexión interna: los tiempos vuelven a cero, el archivo sigue.
    engine
      ..end = 2
      ..pos = 0
      ..start = 0;
    await live(s, 5 * 60);
    expect(s.trimmer.liveBytes, lessThan(before + 20 * mb));
    expect(punched.last.$1 + punched.last.$2,
        greaterThan(20 * 60 * mb - 960 * mb));
    // Y solo se ofrece lo que hay desde el reinicio.
    expect(s.state.value!.available.inSeconds, inInclusiveRange(280, 300));
    expect(engine.reopened, 0);
    await s.dispose();
  });

  test('ajusta el índice en memoria a la ventana', () async {
    final s = make();
    await s.applyOptions();
    engine.end = 3;
    await live(s, 125);
    // 20 KB/s × (900 + 180) s × 1,3 ≈ 28 MB.
    final cap = int.parse(engine.props['demuxer-max-bytes']!);
    expect(cap, inInclusiveRange(16 * mb, 40 * mb));
    await s.dispose();
  });
}
