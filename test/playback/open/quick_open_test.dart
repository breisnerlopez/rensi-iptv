import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/open/quick_open.dart';
import 'package:rensi_iptv/playback/open/quick_open_server.dart';

import 'quick_open_support.dart';

const _mega = 1024 * 1024;

void main() {
  late FakeProvider provider;
  late Directory cache;
  late Uint8List film;
  late int index; // dónde empieza el índice

  /// Lo guardado en el disco por esta prueba: `true`, un índice; `false`, un principio.
  late List<bool> saved;
  late StreamSubscription<bool> heardSaved;

  setUp(() async {
    film = clipWithFarIndex(12 * _mega);
    index = film.length - 7953;
    provider = await FakeProvider.start({'1.mp4': film, '2.ts': film});
    cache = await Directory.systemTemp.createTemp('arranque');
    QuickOpen.allowLoopback = true;
    QuickOpen.cacheDirectory = cache;
    saved = [];
    heardSaved = QuickOpen.saved.listen(saved.add);
    await QuickOpen.ready();
  });
  tearDown(() async {
    await heardSaved.cancel();
    await QuickOpen.stop();
    await provider.stop();
    await cache.delete(recursive: true);
    QuickOpen.allowLoopback = false;
    QuickOpen.cacheDirectory = null;
  });

  /// Lo que hace FFmpeg con un MP4 de índice al final. Abre la nueva antes de
  /// cerrar la anterior.
  ///
  /// Hasta el salto solo llegan 2 MB: aquí no hay red de por medio y, con la máquina
  /// cargada, daba tiempo a recibir la película entera con su índice. Entonces no se
  /// pide aparte ni se guarda, y la prueba comprueba otra cosa.
  Future<Reader> openLikeMpv(String url, int position) async {
    final hold = provider.holdAfter;
    provider.holdAfter ??= 2 * _mega;
    final first = await Reader.open(url, 0);
    expectBytes(await first.read(40), film, 0, 40);
    final second = await Reader.open(url, index);
    first.close();
    provider.holdAfter = hold;
    expectBytes(await second.read(film.length - index), film, index);
    final third = await Reader.open(url, position);
    second.close();
    return third;
  }

  /// Vuelve cuando se ha escrito un índice ([tail]) o un principio.
  Future<void> untilSaved({required bool tail}) async {
    if (saved.contains(tail)) return;
    // Con plazo: una prueba que caduca sigue viva y ensucia las siguientes.
    await QuickOpen.saved
        .firstWhere((t) => t == tail)
        .timeout(const Duration(seconds: 20));
  }

  /// Una primera vez entera: lo guardado, escrito, y nada abierto ni por pedir. Lee
  /// más de lo que llegó antes del salto para que la continuación ya esté pedida.
  Future<void> openAndSave(String url) async {
    final play = await openLikeMpv(QuickOpen.urlFor(url, resume: false), 48);
    await play.read(3 * _mega);
    play.close();
    await untilSaved(tail: false);
    await untilSaved(tail: true);
    while (provider.open > 0) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 400));

  test('empezar por el principio: nunca dos conexiones, y la imagen no espera a '
      'la tercera', () async {
    provider.latency = const Duration(milliseconds: 600);
    final play = await openLikeMpv(
        QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 48);
    expect(play.status, 206);
    final w = Stopwatch()..start();
    expectBytes(await play.read(_mega), film, 48, 48 + _mega);
    expect(w.elapsedMilliseconds, lessThan(400),
        reason: 'sale de lo recibido antes de ir a por el índice');
    // Entero y sin un byte cambiado, también al pasar a la continuación.
    expectBytes(await play.read(film.length - 48), film, 48);
    expect(provider.asked, hasLength(3), reason: 'las mismas que directo');
    expect(provider.asked.take(2), [0, index]);
    expect(provider.asked.last, greaterThan(_mega));
    expect(provider.most, 1);
    expect(provider.agents.toSet(), {'libmpv'}, reason: 'el proveedor ve a mpv');
    play.close();
  });

  test('reanudar lo ya abierto una vez: una sola petición', () async {
    final url = provider.url('1.mp4');
    await openAndSave(url);
    provider.asked.clear();

    final play =
        await openLikeMpv(QuickOpen.urlFor(url, resume: true), 5 * _mega);
    expectBytes(await play.read(100), film, 5 * _mega, 5 * _mega + 100);
    expect(provider.asked, [5 * _mega]);
    play.close();
  });

  test('un salto a lo ya recibido, con la petición anterior aún abierta, llega '
      'entero', () async {
    final url = QuickOpen.urlFor(provider.url('1.mp4'), resume: false);
    final first = await Reader.open(url, 0);
    await first.read(3 * _mega);
    final second = await Reader.open(url, _mega);
    first.close();
    expectBytes(await second.read(film.length - _mega), film, _mega);
    expect(provider.most, 1);
    second.close();
  });

  test('y si la segunda se va, la primera sigue por donde iba', () async {
    final url = QuickOpen.urlFor(provider.url('1.mp4'), resume: false);
    final first = await Reader.open(url, 0);
    await first.read(3 * _mega);
    final second = await Reader.open(url, _mega);
    await second.read(100);
    second.close();
    expectBytes(await first.read(film.length), film, 0);
    expect(provider.most, 1);
    first.close();
  });

  group('índice adelantado', () {
    test('al reproducir ya está: solo se pide la película, y nunca dos a la vez',
        () async {
      final url = provider.url('1.mp4');
      await QuickOpen.ahead(url);
      expect(provider.asked, [0, isNot(index), index],
          reason: 'el principio, el relleno que hay tras los datos y el índice');
      await settle();
      expect((provider.most, provider.open), (1, 0));
      provider.asked.clear();

      final play = await openLikeMpv(QuickOpen.urlFor(url, resume: false), 48);
      expectBytes(await play.read(3 * _mega), film, 48, 48 + 3 * _mega);
      expect(provider.asked, isNot(contains(index)));
      expect(provider.most, 1);
      play.close();
    });

    test('reproducir a mitad: se corta antes, y lo bajado sirve', () async {
      // Un índice que tarda: 20 MB a 64 KB cada 4 ms.
      final moov = Uint8List(20 * _mega)
        ..buffer.asByteData().setUint32(0, 20 * _mega)
        ..setRange(4, 8, 'moov'.codeUnits);
      film = Uint8List.fromList([...film.sublist(0, index), ...moov]);
      provider
        ..files['1.mp4'] = film
        ..maxOpen = 1
        ..pace = const Duration(milliseconds: 4);
      final url = provider.url('1.mp4');
      final ahead = QuickOpen.ahead(url);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(provider.asked.last, index);

      final play = await openLikeMpv(QuickOpen.urlFor(url, resume: false), 48);
      await ahead;
      expectBytes(await play.read(_mega), film, 48, 48 + _mega);
      expect(provider.most, 1);
      expect(provider.refused, 0, reason: 'cuenta de una sola conexión');
      expect(provider.asked.where((a) => a == index), hasLength(1));
      expect(provider.asked.where((a) => a > index), hasLength(1),
          reason: 'el índice sigue por donde se cortó');
      play.close();
    });

    test('al salir de la ficha vuelve con la conexión cerrada', () async {
      provider.latency = const Duration(milliseconds: 500);
      unawaited(QuickOpen.ahead(provider.url('1.mp4')));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(provider.open, 1);
      await QuickOpen.stopAhead();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(provider.open, 0);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(provider.asked, [0], reason: 'no sigue con la segunda');
    });

    test('con algo abriéndose no pide nada, y un rechazo no se repite', () async {
      final play = await openLikeMpv(
          QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 48);
      await play.read(100);
      await settle(); // la continuación
      final before = provider.asked.length;
      provider.files['3.mp4'] = film;
      await QuickOpen.ahead(provider.url('3.mp4'));
      expect(provider.asked, hasLength(before));
      play.close();
      await settle();

      provider.refuse = true;
      await QuickOpen.ahead(provider.url('3.mp4'));
      await settle();
      expect(QuickOpen.providerFailed, isTrue);
      final refused = provider.refused;
      await QuickOpen.ahead(provider.url('3.mp4'));
      expect(provider.refused, refused);
    });

    test('otro aparato con la misma cuenta: un corte como mucho, y se deja',
        () async {
      final moov = Uint8List(20 * _mega)
        ..buffer.asByteData().setUint32(0, 20 * _mega)
        ..setRange(4, 8, 'moov'.codeUnits);
      film = Uint8List.fromList([...film.sublist(0, index), ...moov]);
      provider
        ..files['1.mp4'] = film
        ..files['3.mp4'] = film
        ..evict = true
        ..pace = const Duration(milliseconds: 20);
      // El otro aparato, que vuelve a entrar en cuanto lo echan.
      var cuts = 0, stop = false;
      addTearDown(() => stop = true);
      final port = provider.port;
      final other = () async {
        while (!stop) {
          final socket = await Socket.connect('127.0.0.1', port);
          socket.write('GET /movie/u/p/2.ts HTTP/1.1\r\nHost: x\r\n'
              'User-Agent: otro\r\n\r\n');
          final out = Timer.periodic(const Duration(milliseconds: 50), (_) {
            if (stop) socket.destroy();
          });
          await socket.drain<void>().catchError((_) {});
          out.cancel();
          socket.destroy();
          if (stop) return;
          cuts++;
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
      }();
      await settle();
      int mine() => provider.agents.where((a) => a == 'libmpv').length;

      await QuickOpen.ahead(provider.url('1.mp4'));
      await Future<void>.delayed(const Duration(seconds: 3));
      // Principio, relleno e índice, seguidos: lo echan por el camino y ahí acaba.
      expect(mine(), lessThanOrEqualTo(3));
      expect(cuts, lessThanOrEqualTo(2));
      expect(QuickOpen.aheadPaused, isTrue);

      // Ni insiste en esta ficha ni prueba en la siguiente.
      final before = (mine(), cuts);
      await QuickOpen.ahead(provider.url('1.mp4'));
      await QuickOpen.ahead(provider.url('3.mp4'));
      await Future<void>.delayed(const Duration(seconds: 1));
      expect((mine(), cuts), before);
      stop = true;
      await other;
    });

    test('un corte a mitad no se reanuda, y reproducir sigue funcionando',
        () async {
      provider.cutAfter = 128 * 1024;
      final url = provider.url('1.mp4');
      await QuickOpen.ahead(url);
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(provider.asked, [0]);
      expect(QuickOpen.aheadPaused, isTrue);
      final play = await openLikeMpv(QuickOpen.urlFor(url, resume: false), 48);
      expectBytes(await play.read(3 * _mega), film, 48, 48 + 3 * _mega);
      play.close();
    });

    test('un MKV o un canal no se adelantan', () async {
      provider.files['4.mkv'] = film;
      await QuickOpen.ahead(provider.url('4.mkv'));
      await QuickOpen.ahead(provider.url('2.ts'));
      expect(provider.asked, isEmpty);
    });
  });

  test('también si estaba esperando datos: ninguna lectura se corta', () async {
    provider.pace = const Duration(milliseconds: 3); // unos 20 MB/s
    final url = QuickOpen.urlFor(provider.url('1.mp4'), resume: false);
    final failures = <Object>[];
    final heard = QuickOpen.failures.listen(failures.add);
    var cut = 0;
    for (var i = 0; i < 8; i++) {
      final first = await Reader.open(url, 0);
      final all = first.read(film.length);
      await Future<void>.delayed(Duration(milliseconds: 60 + 7 * i));
      final second = await Reader.open(url, _mega);
      await second.read(100);
      second.close();
      final got = await all
          .timeout(const Duration(seconds: 6), onTimeout: () => Uint8List(0));
      if (got.length != film.length) cut++;
      first.close();
      await settle();
    }
    await heard.cancel();
    expect(cut, 0);
    expect(failures, isEmpty);
    expect(provider.most, 1);
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('un índice guardado de 38 MB se sirve por trozos: la memoria no se dispara',
      () async {
    final piece = IndexPiece(4 * _mega, 42 * _mega, 'video/mp4',
        Uint8List(38 * _mega)..setRange(4, 8, 'moov'.codeUnits));
    expect(piece.slice(piece.start).length, IndexPiece.maxSlice);
    expect(piece.slice(piece.end - 10).length, 10);

    await IndexCache(cache).write(provider.url('1.mp4'), piece, tail: true);
    await IndexCache(cache).write(provider.url('1.mp4'),
        IndexPiece(0, 42 * _mega, 'video/mp4', Uint8List(100)), tail: false);
    final socket = await Socket.connect(InternetAddress.loopbackIPv4,
        Uri.parse(QuickOpen.urlFor(provider.url('1.mp4'), resume: true)).port);
    int? before; // con el índice ya leído del disco
    var got = 0, most = 0;
    final done = Completer<void>();
    socket.listen((bytes) {
      got += bytes.length;
      final now = ProcessInfo.currentRss - (before ??= ProcessInfo.currentRss);
      if (now > most) most = now;
      if (got > piece.bytes.length && !done.isCompleted) done.complete();
    });
    final path = Uri.parse(QuickOpen.urlFor(provider.url('1.mp4'), resume: true)).path;
    socket.write('GET $path HTTP/1.1\r\nHost: x\r\n'
        'Range: bytes=${piece.start}-\r\n\r\n');
    await done.future.timeout(const Duration(seconds: 20));
    socket.destroy();
    // ignore: avoid_print
    print('memoria: +${most ~/ _mega} MB');
    expect(most, lessThan(90 * _mega), reason: 'de una vez pasa de 140 MB');
    expect(provider.asked, isEmpty);
  });

  /// Cambia la película por otra con un índice de 20 MB.
  Uint8List bigIndex() {
    Uint8List box(int size, String kind) => Uint8List(size)
      ..buffer.asByteData().setUint32(0, size)
      ..setRange(4, 8, kind.codeUnits);
    final moov = box(20 * _mega, 'moov');
    for (var i = 8; i < moov.length; i += 997) {
      moov[i] = i & 0xff;
    }
    film = Uint8List.fromList(
        [...box(32, 'ftyp'), ...box(12 * _mega, 'mdat'), ...moov]);
    index = film.length - moov.length;
    provider.files['1.mp4'] = film;
    return moov;
  }

  test('un índice de 20 MB también se guarda: la segunda vez no se vuelve a bajar',
      () async {
    final moov = bigIndex();
    Future<void> once() async => (await openLikeMpv(
            QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 48))
        .close();
    await once();
    await untilSaved(tail: true);
    expect(IndexCache(cache).read(provider.url('1.mp4'), tail: true),
        completion(isA<IndexPiece>().having((p) => p.bytes.length, 'n', moov.length)));
    provider.asked.clear();

    await once();
    expect(provider.asked, isNot(contains(index)));
  });

  test('el aviso de uno ya parado no apaga al que está en marcha', () async {
    for (var i = 0; i < 20; i++) {
      await QuickOpen.stop();
      await QuickOpen.ready();
      (await Reader.open(QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 0))
          .close();
      expect(QuickOpen.running, isTrue, reason: 'vez $i');
    }
  });

  test('con la red de la TV: la segunda vez el índice ya no se pide', () async {
    // Lo medido: del principio llegan unos 80 KB antes del salto y menos de 256
    // en total, así que esa pieza no se guarda; el índice llega hasta el último
    // byte del archivo; y al acabar vuelve a 52.
    const got = 192 * 1024;
    final url = provider.url('1.mp4');
    Future<void> once() async {
      final play = await openLikeMpv(QuickOpen.urlFor(url, resume: false), 52);
      expectBytes(await play.read(300 * 1024), film, 52, 52 + 300 * 1024);
      play.close();
    }

    provider.holdAfter = got;
    await once();
    expect(provider.asked, [0, index, got]);
    await untilSaved(tail: true);
    await untilSaved(tail: false);
    expect(
        {for (final f in cache.listSync()) f.path.split('.').last}, {'f', 'p'},
        reason: 'el índice, y del principio lo que llegó');
    provider
      ..asked.clear()
      ..holdAfter = null; // sin ir a por el índice, la primera conexión sigue
    await once();
    expect(provider.asked, [0]);
    expect(provider.most, 1);
  });

  test('con la red de la TV: retomar es una sola petición, la del punto', () async {
    // Antes eran dos: del principio no llegaban los 256 KB que se pedían para
    // guardarlo, y cada vez se volvía a pedir solo para ver dónde está el índice.
    const got = 96 * 1024;
    final url = provider.url('1.mp4');
    provider.holdAfter = got;
    final first = await openLikeMpv(QuickOpen.urlFor(url, resume: false), 52);
    expectBytes(await first.read(200 * 1024), film, 52, 52 + 200 * 1024);
    first.close();
    await untilSaved(tail: true);
    await untilSaved(tail: false);
    while (provider.open > 0) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    provider
      ..asked.clear()
      ..most = 0
      ..latency = const Duration(milliseconds: 300);

    final clock = Stopwatch()..start();
    final play =
        await openLikeMpv(QuickOpen.urlFor(url, resume: true), 5 * _mega);
    expectBytes(await play.read(100), film, 5 * _mega, 5 * _mega + 100);
    expect(provider.asked, [5 * _mega]);
    expect(clock.elapsedMilliseconds, lessThan(2 * 300),
        reason: 'lo que tarda una petición, no dos');
    expect(provider.most, 1);
    play.close();
  });

  test('del principio llegó demasiado poco: no se guarda, y retomar lo pide',
      () async {
    final url = provider.url('1.mp4');
    provider
      ..step = 8 * 1024
      ..holdAfter = minHead ~/ 2;
    final first = await Reader.open(QuickOpen.urlFor(url, resume: false), 0);
    expectBytes(await first.read(40), film, 0, 40);
    final second = await Reader.open(QuickOpen.urlFor(url, resume: false), index);
    first.close();
    expectBytes(await second.read(film.length - index), film, index);
    second.close();
    await untilSaved(tail: true);
    await settle();
    expect([for (final f in cache.listSync()) f.path.split('.').last], ['f']);
    provider
      ..asked.clear()
      ..holdAfter = null;

    final play =
        await openLikeMpv(QuickOpen.urlFor(url, resume: true), 5 * _mega);
    expectBytes(await play.read(100), film, 5 * _mega, 5 * _mega + 100);
    expect(provider.asked, [0, 5 * _mega]);
    expect(provider.most, 1);
    play.close();
  });

  group('incógnito', () {
    /// Nombre, tamaño y fecha de cada archivo de la carpeta.
    Map<String, (int, DateTime)> files() => {
          for (final f in cache.listSync().whereType<File>())
            f.path.split('/').last: (f.lengthSync(), f.lastModifiedSync()),
        };

    Future<void> closed() async {
      while (provider.open > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await settle();
    }

    test('no deja nada en el disco, y retomar funciona: cuesta lo que la '
        'primera vez', () async {
      final url = provider.url('1.mp4');
      QuickOpen.setPrivate(true);
      final first = await openLikeMpv(QuickOpen.urlFor(url, resume: false), 48);
      expectBytes(await first.read(3 * _mega), film, 48, 48 + 3 * _mega);
      // Mientras se ve, el índice está en memoria: volver a él no lo pide.
      final asked = provider.asked.length;
      final again = await Reader.open(QuickOpen.urlFor(url, resume: false), index);
      expectBytes(await again.read(100), film, index, index + 100);
      expect(provider.asked, hasLength(asked));
      again.close();
      first.close();
      await closed();
      expect(files(), isEmpty);
      expect(saved, isEmpty);

      provider.asked.clear();
      final play =
          await openLikeMpv(QuickOpen.urlFor(url, resume: true), 10 * _mega);
      expectBytes(await play.read(100), film, 10 * _mega, 10 * _mega + 100);
      expect(provider.asked, [0, index, 10 * _mega]);
      expect(provider.most, 1);
      play.close();
      await closed();
      expect(files(), isEmpty);
    });

    test('lo guardado en una sesión normal se lee, pero ni se amplía ni cambia '
        'de fecha', () async {
      final url = provider.url('1.mp4');
      await openAndSave(url);
      final old = DateTime(2020, 5, 17);
      for (final f in cache.listSync().whereType<File>()) {
        f.setLastModifiedSync(old);
      }
      final before = files();
      expect(before, hasLength(2));
      provider.asked.clear();

      QuickOpen.newSession(); // otro reproductor, otro día
      QuickOpen.setPrivate(true);
      final play =
          await openLikeMpv(QuickOpen.urlFor(url, resume: true), 10 * _mega);
      expectBytes(await play.read(100), film, 10 * _mega, 10 * _mega + 100);
      expect(provider.asked, [10 * _mega], reason: 'un solo viaje');
      play.close();
      // Y desde el principio, que vuelve a bajar las dos piezas.
      final whole = await openLikeMpv(QuickOpen.urlFor(url, resume: false), 48);
      expectBytes(await whole.read(3 * _mega), film, 48, 48 + 3 * _mega);
      whole.close();
      await closed();
      expect(files(), before);
    });

    test('al pasar a incógnito a mitad, lo que esa apertura había escrito se '
        'borra; lo de otros títulos, no', () async {
      provider.files['3.mp4'] = film;
      await openAndSave(provider.url('3.mp4'));
      final other = files();
      saved.clear();
      QuickOpen.newSession(); // otro reproductor

      final play = await openLikeMpv(
          QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 48);
      expectBytes(await play.read(3 * _mega), film, 48, 48 + 3 * _mega);
      await untilSaved(tail: true);
      expect(files().length, greaterThan(other.length));
      QuickOpen.setPrivate(true);
      await settle();
      expect(files(), other);
      expectBytes(await play.read(_mega), film, 48, 48 + _mega);
      play.close();
      await closed();
      expect(files(), other, reason: 'ni al cerrar');

      // Fuera de incógnito, otra apertura vuelve a guardar.
      QuickOpen.setPrivate(false);
      await openAndSave(provider.url('1.mp4'));
      expect(files().length, other.length + 2);
    });

    test('también si al pasar a incógnito no hay nadie leyendo: entre el '
        'principio y el índice, o ya cerrado', () async {
      final url = QuickOpen.urlFor(provider.url('1.mp4'), resume: false);
      provider.holdAfter = 96 * 1024;
      final first = await Reader.open(url, 0);
      expectBytes(await first.read(40), film, 0, 40);
      first.close();
      await untilSaved(tail: false);
      await closed(); // nadie: el título queda sin clientes
      final second = await Reader.open(url, index);
      expectBytes(await second.read(film.length - index), film, index);
      second.close();
      await untilSaved(tail: true);
      await closed();
      expect(files(), hasLength(2));

      QuickOpen.setPrivate(true);
      await settle();
      expect(files(), isEmpty);
    });

    test('un servidor de pases de un solo uso se aprende, pero no se apunta',
        () async {
      provider
        ..redirect = true
        ..passUses = 1;
      QuickOpen.setPrivate(true);
      final play = await openLikeMpv(
          QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 48);
      expectBytes(await play.read(film.length - 48), film, 48);
      expect(provider.stale, 1);
      play.close();
      await closed();
      expect(files(), isEmpty);
    });
  });

  group('proveedor que redirige', () {
    setUp(() => provider.redirect = true);

    test('la dirección a la que manda se vuelve a usar mientras se abre: un solo '
        '302 en vez de tres', () async {
      provider.latency = const Duration(milliseconds: 300);
      final clock = Stopwatch()..start();
      final play = await openLikeMpv(
          QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 48);
      expectBytes(await play.read(3 * _mega), film, 48, 48 + 3 * _mega);
      expect(provider.asked.take(2), [0, index]);
      expect(provider.asked, hasLength(3));
      expect(provider.redirects, 1);
      expect(provider.stale, 0);
      expect(provider.most, 1);
      expect(clock.elapsedMilliseconds, lessThan(6 * 300),
          reason: 'cuatro viajes, no seis');
      expect(provider.agents.toSet(), {'libmpv'}, reason: 'el proveedor ve a mpv');
      play.close();
    });

    test('pases de un solo uso: se pide como siempre, entero y sin un fallo, y '
        'con ese servidor no se vuelve a intentar', () async {
      provider.passUses = 1;
      final play = await openLikeMpv(
          QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 48);
      expect(play.status, 206);
      expectBytes(await play.read(film.length - 48), film, 48);
      expect(provider.stale, 1, reason: 'un intento, y se aprende');
      expect(provider.redirects, 3);
      expect(provider.most, 1);
      play.close();
      while (provider.open > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }

      // Otro título del mismo servidor: ya ni se intenta.
      provider.files['3.mp4'] = film;
      provider.redirects = 0;
      final other = await openLikeMpv(
          QuickOpen.urlFor(provider.url('3.mp4'), resume: false), 48);
      expectBytes(await other.read(3 * _mega), film, 48, 48 + 3 * _mega);
      expect(provider.stale, 1);
      expect(provider.redirects, 3);
      other.close();
    });

    test('y se recuerda al arrancar otra vez, sin el nombre del servidor',
        () async {
      provider.passUses = 1;
      final play = await openLikeMpv(
          QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 48);
      expectBytes(await play.read(3 * _mega), film, 48, 48 + 3 * _mega);
      play.close();
      expect(provider.stale, 1);
      await settle();
      final note = File('${cache.path}/un-uso').readAsStringSync();
      expect(note, matches(RegExp(r'^[0-9a-f]{40}\n$')));
      expect(note, isNot(contains('127.0.0.1')));
      expect(note, isNot(contains('${provider.port}')));

      await QuickOpen.stop();
      await QuickOpen.ready();
      provider.files['3.mp4'] = film;
      final other = await openLikeMpv(
          QuickOpen.urlFor(provider.url('3.mp4'), resume: false), 48);
      expectBytes(await other.read(3 * _mega), film, 48, 48 + 3 * _mega);
      expect(provider.stale, 1, reason: 'ni un intento más');
      other.close();
    });

    for (final answer in ['200', 'total']) {
      test('un pase ya usado que contesta otra cosa ($answer): no se sirve, se '
          'pide como siempre y el servidor queda como de un solo uso', () async {
        provider
          ..passUses = 1
          ..spentAnswer = answer;
        final play = await openLikeMpv(
            QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 48);
        expectBytes(await play.read(film.length - 48), film, 48);
        expect(provider.stale, 1);
        expect(provider.redirects, 3);
        expect(provider.most, 1);
        play.close();
      });
    }

    test('un pase ya usado que no contesta: 4 s de espera y se pide como '
        'siempre; una vez puede ser la red, a la segunda se deja', () async {
      provider
        ..passUses = 1
        ..spentAnswer = 'calla';
      final url = QuickOpen.urlFor(provider.url('1.mp4'), resume: false);
      final first = await Reader.open(url, 0);
      expectBytes(await first.read(40), film, 0, 40);
      final clock = Stopwatch()..start();
      final second = await Reader.open(url, index);
      first.close();
      expectBytes(await second.read(film.length - index), film, index);
      expect(clock.elapsedMilliseconds, inInclusiveRange(3800, 7000));
      expect(provider.stale, 1);
      expect(File('${cache.path}/un-uso').existsSync(), isFalse,
          reason: 'un retraso no condena al servidor');

      // Otra vez calla: ya son dos.
      // Lejos de lo ya recibido del principio: hay que pedirlo.
      final third = await Reader.open(url, 10 * _mega);
      second.close();
      expectBytes(await third.read(100), film, 10 * _mega, 10 * _mega + 100);
      expect(provider.stale, 2);
      third.close();
      await settle();
      expect(File('${cache.path}/un-uso').existsSync(), isTrue);
      final last = await Reader.open(url, 11 * _mega);
      expectBytes(await last.read(100), film, 11 * _mega, 11 * _mega + 100);
      expect(provider.stale, 2, reason: 'ya no se intenta');
      expect(provider.most, 1);
      last.close();
    });

    test('a otro servidor no van las credenciales; al mismo, sí', () async {
      const more = 'Authorization: Basic YTpi\r\nCookie: s=1\r\n';
      final url = QuickOpen.urlFor(provider.url('1.mp4'), resume: false);
      final same = await Reader.open(url, 0, more: more);
      expectBytes(await same.read(100), film, 0, 100);
      same.close();
      expect(provider.secrets, hasLength(2));
      expect(provider.secrets.map((s) => s.$2).toSet(), {'Basic YTpi'});
      expect(provider.secrets.map((s) => s.$3).toSet(), {'s=1'});
      while (provider.open > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }

      provider
        ..secrets.clear()
        ..agents.clear()
        ..passHost = 'localhost';
      final away = await Reader.open(
          QuickOpen.urlFor('${provider.url('1.mp4')}?b', resume: false),
          0,
          more: more);
      expect(away.status, 206);
      expectBytes(await away.read(100), film, 0, 100);
      away.close();
      expect(provider.secrets, hasLength(2));
      expect(provider.secrets.first, ('127.0.0.1', 'Basic YTpi', 's=1'));
      expect(provider.secrets.last, ('localhost', null, null));
      expect(provider.agents, ['libmpv'], reason: 'lo demás sí llega');
    });

    test('redirecciones sin fin: 502 al reproductor tras seis viajes', () async {
      provider.loop = true;
      final play = await Reader.open(
          QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 0);
      expect(play.status, 502);
      expect(provider.redirects, 6);
      expect(provider.asked, isEmpty);
      play.close();
    });

    test('redirección a algo que no es http: 502, y no se sigue', () async {
      provider.location = 'ftp://127.0.0.1/1.mp4';
      final play = await Reader.open(
          QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 0);
      expect(play.status, 502);
      expect(provider.redirects, 1);
      expect(provider.asked, isEmpty);
      play.close();
    });

    test('retomar lo ya abierto: una petición, con su 302', () async {
      final url = provider.url('1.mp4');
      await openAndSave(url);
      // Otro día: del pase de entonces no queda nada.
      await QuickOpen.stop();
      await QuickOpen.ready();
      provider
        ..asked.clear()
        ..redirects = 0;

      final play =
          await openLikeMpv(QuickOpen.urlFor(url, resume: true), 5 * _mega);
      expectBytes(await play.read(100), film, 5 * _mega, 5 * _mega + 100);
      expect(provider.asked, [5 * _mega]);
      expect(provider.redirects, 1);
      play.close();
    });

    test('un rechazo tras la redirección llega tal cual al reproductor', () async {
      provider.refuse = true;
      final play = await Reader.open(
          QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 0);
      expect(play.status, 403);
      play.close();
    });

    test('un corte del proveedor a mitad se continúa sin que se note, sin otro 302',
        () async {
      provider.cutAfter = 2 * _mega;
      final play = await Reader.open(
          QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 0);
      expectBytes(await play.read(film.length), film, 0);
      expect(provider.asked, hasLength(2));
      expect(provider.redirects, 1);
      play.close();
    });
  });

  test('si el archivo cambió, no se mezcla con lo guardado: avisa y lo olvida',
      () async {
    final url = provider.url('1.mp4');
    await openAndSave(url);
    expect(cache.listSync(), hasLength(2));
    provider.files['1.mp4'] = clipWithFarIndex(11 * _mega);

    final failure = QuickOpen.failures.first;
    final local = QuickOpen.urlFor(url, resume: true);
    final first = await Reader.open(local, 0);
    final play = Reader.open(local, 5 * _mega);
    expect((await failure).url, url);
    await settle();
    expect(cache.listSync(), isEmpty);
    first.close();
    await QuickOpen.stop();
    await play.then((r) => r.close());
  });

  test('cuenta de una sola conexión: ni un rechazo', () async {
    provider.maxOpen = 1;
    final play = await openLikeMpv(
        QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 48);
    expectBytes(await play.read(100), film, 48, 148);
    await settle();
    expect(provider.refused, 0);
    expect(provider.most, 1);
    play.close();
  });

  test('si el proveedor tarda en dar por cerrada la anterior, insiste', () async {
    provider
      ..maxOpen = 1
      ..grace = const Duration(milliseconds: 700);
    final play = await openLikeMpv(
        QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 48);
    expectBytes(await play.read(3 * _mega), film, 48, 48 + 3 * _mega);
    expect(provider.most, 1);
    expect(provider.refused, lessThanOrEqualTo(4));
    play.close();
  });

  test('otro título: la conexión del anterior se cierra antes', () async {
    provider.files['3.mp4'] = film;
    final old = await openLikeMpv(
        QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 48);
    await old.read(100);
    final play = await openLikeMpv(
        QuickOpen.urlFor(provider.url('3.mp4'), resume: false), 48);
    expectBytes(await play.read(3 * _mega), film, 48, 48 + 3 * _mega);
    old.close();
    await settle();
    expect(provider.most, 1);
    expect(provider.open, lessThanOrEqualTo(1));
    play.close();
  });

  test('un rechazo al abrir llega tal cual al reproductor', () async {
    provider.refuse = true;
    final r = await Reader.open(
        QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 0);
    expect(r.status, 403);
    r.close();
  });

  test('un corte del proveedor a mitad se continúa sin que se note', () async {
    provider.cutAfter = 3 * _mega;
    final r = await Reader.open(
        QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 0);
    expectBytes(await r.read(film.length), film, 0);
    expect(provider.asked, hasLength(2));
    r.close();
  });

  test('al salir no queda nada abierto con el proveedor', () async {
    final play = await openLikeMpv(
        QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 48);
    await play.read(100);
    play.close();
    await settle();
    expect(provider.open, 0);
  });

  test('saltos: ninguna conexión de más y una sola abierta', () async {
    var play = await openLikeMpv(
        QuickOpen.urlFor(provider.url('1.mp4'), resume: false), 48);
    await play.read(100);
    await settle();
    provider.asked.clear();
    for (final at in [11 * _mega, 2 * _mega, 10 * _mega]) {
      final next = await Reader.open(QuickOpen.urlFor(provider.url('1.mp4'), resume: false), at);
      play.close();
      play = next;
      expectBytes(await play.read(100), film, at, at + 100);
      await settle();
    }
    expect(provider.asked, [11 * _mega, 2 * _mega, 10 * _mega]);
    expect(provider.most, 1);
    play.close();
  });

  test('dónde está el índice, según lo primero que se ve', () {
    Uint8List boxes(List<(int, String)> all) => Uint8List.fromList([
          for (final (size, kind) in all) ...[
            ...(ByteData(4)..setUint32(0, size)).buffer.asUint8List(),
            ...kind.codeUnits,
            if (size < 100) ...Uint8List(size - 8),
          ],
          ...Uint8List(16),
        ]);
    expect(farIndex(boxes([(32, 'ftyp'), (8, 'free'), (5000, 'mdat')]), 9000, 0), 5040);
    expect(farIndex(boxes([(32, 'ftyp'), (5000, 'moov')]), 9000, 0), isNull);
    expect(farIndex(boxes([(32, 'ftyp'), (8968, 'mdat')]), 9000, 0), isNull);
    expect(farIndex(boxes([(500, 'free')]), 9000, 5040), 5540);
    expect(farIndex(boxes([(500, 'moov')]), 9000, 5040), isNull);
    expect(farIndex(Uint8List(64), 9000, 0), isNull);
  });

  test('del principio de un MP4 basta con ver dónde empiezan los datos', () {
    Uint8List boxes(List<(int, String)> all) => Uint8List.fromList([
          for (final (size, kind) in all) ...[
            ...(ByteData(4)..setUint32(0, size)).buffer.asUint8List(),
            ...kind.codeUnits,
            if (size < 100) ...Uint8List(size - 8),
          ],
          ...Uint8List(16),
        ]);
    expect(leastHead(boxes([(32, 'ftyp'), (8, 'free'), (5000, 'mdat')])), minHead);
    expect(leastHead(boxes([(32, 'ftyp'), (5000, 'moov')])), 0,
        reason: 'el índice va delante: hace falta entero');
    expect(leastHead(boxes([(32, 'ftyp'), (5000, 'wide')])), 0,
        reason: 'aún no se ve dónde empiezan los datos');
    expect(leastHead(Uint8List(64)), 0);
    expect(leastHead(Uint8List(4)), 0);
  });

  test('solo películas y episodios con índice; el resto, dirección de siempre', () {
    for (final url in [
      'http://h/live/u/p/1.ts',
      'http://h/x/index.m3u8',
      '/data/clip.mp4',
      'rtmp://h/v.mp4',
    ]) {
      expect(QuickOpen.urlFor(url, resume: false), url);
    }
    final local = QuickOpen.urlFor(provider.url('1.mp4'), resume: false);
    expect(local, isNot(contains('/u/p/')), reason: 'sin la clave de la cuenta');
    expect(local, endsWith('.mp4'));
    expect(QuickOpen.original(local), provider.url('1.mp4'));
    expect(QuickOpen.original('http://otra'), 'http://otra');
  });

  test('qué se guarda: índice de MP4 y de Matroska, nada más', () {
    Uint8List box(int size, String kind) =>
        Uint8List(64)..setRange(0, 8, [0, 0, size >> 8, size & 255, ...kind.codeUnits]);
    expect(neededBytes(box(500, 'moov'), 1000, 9000), 500);
    expect(neededBytes(box(500, 'mdat'), 1000, 9000), 0);
    expect(
        neededBytes(Uint8List(64)..setRange(0, 4, [0x1C, 0x53, 0xBB, 0x6B]),
            1000, 9000),
        8000);
    expect(neededBytes(Uint8List(64), 0, 9000), 0);
  });

  test('lo que contestó el proveedor es de cada título y de cada apertura',
      () async {
    provider.files['3.mp4'] = film;
    provider.refuse = true;
    final url = provider.url('1.mp4');
    final local = QuickOpen.urlFor(url, resume: false);
    final client = HttpClient();
    await (await (await client.getUrl(Uri.parse(local))).close()).drain<void>();
    client.close(force: true);
    await settle();
    expect(QuickOpen.statusOf(url), 403);
    expect(QuickOpen.statusOf(provider.url('3.mp4')), isNull);
    QuickOpen.urlFor(url, resume: false);
    expect(QuickOpen.statusOf(url), isNull);
  });

  test('la carpeta de índices no crece sin límite', () async {
    final c = IndexCache(cache, maxBytes: 3000);
    for (var i = 0; i < 5; i++) {
      await c.write('u$i', IndexPiece(0, 5000, 't', Uint8List(1000)), tail: true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(cache.listSync().length, lessThanOrEqualTo(2));
    expect(await c.read('u0', tail: true), isNull);
    expect((await c.read('u4', tail: true))!.bytes, hasLength(1000));
  });
}
