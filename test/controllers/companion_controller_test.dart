// «Manejar la TV» desde el móvil, sin pantalla: encontrar la TV, entrar,
// perderla y recuperarla, escribir, manejar lo que se ve y pasarlo a otra TV.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/companion_controller.dart';
import 'package:rensi_iptv/controllers/companion_models.dart';
import 'package:rensi_iptv/controllers/companion_search_model.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/companion_commands.dart';

import 'companion_fake_hub.dart';

Future<void> until(bool Function() done,
    {Duration within = const Duration(seconds: 3), String? why}) async {
  final end = DateTime.now().add(within);
  while (!done()) {
    if (DateTime.now().isAfter(end)) fail('no llegó a: ${why ?? 'condición'}');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late FakeTvBox salon, dormitorio;
  late FakeNetwork net;
  late CompanionController c;

  setUp(() {
    salon = FakeTvBox('Salón', 'tv-salon', pin: '111111');
    dormitorio = FakeTvBox('Dormitorio', 'tv-dormitorio', pin: '222222');
    net = FakeNetwork([salon]);
    c = net.controller();
  });
  tearDown(() => c.dispose());

  /// Ya emparejado con [tv], como la segunda noche.
  Future<void> known(FakeTvBox tv, {bool remembered = true}) async {
    await net.trust.save(tv.id, tv.issue(), name: tv.name);
    if (remembered) net.memory.device = tv.asDevice;
  }

  group('la primera vez', () {
    test('busca, deja elegir, pide el código y entra', () async {
      await c.start();
      expect(c.phase, CompanionPhase.choosing);
      expect(c.tvs.single.name, 'Salón');
      expect(c.isTrusted(c.tvs.single), isFalse);

      await c.choose(c.tvs.single);
      expect(c.phase, CompanionPhase.pin);
      expect(c.forgotten, isFalse);
      expect(salon.calls, isEmpty, reason: 'sin código no se pide nada');

      await c.submitPin('000000');
      expect(c.phase, CompanionPhase.pin);
      expect(c.wrongPin, isTrue);

      await c.submitPin(' 111111 ');
      expect(c.phase, CompanionPhase.ready);
      expect(c.wrongPin, isFalse);
      expect(c.tvName, 'Salón');
      expect(net.memory.device?.tvId, 'tv-salon');
      expect(net.trust.tokens.keys, ['tv-salon']);
    });

    test('ninguna TV en la red', () async {
      net.tvs.clear();
      await c.start();
      expect(c.phase, CompanionPhase.problem);
      expect(c.problem, CompanionProblem.noTv);
      // Encienden la TV y reintenta.
      net.tvs.add(salon);
      await c.retry();
      expect(c.phase, CompanionPhase.choosing);
    });

    test('el móvil con datos móviles: lo dice, no «sin TV»', () async {
      net.wifi = false;
      await c.start();
      expect(c.problem, CompanionProblem.noWifi);
      net.wifi = true;
      await c.retry();
      expect(c.phase, CompanionPhase.choosing);
    });

    test('dos TV: se elige; la ya usada sale primero', () async {
      net.tvs.add(dormitorio);
      await known(salon, remembered: false);
      await c.start();
      expect(c.phase, CompanionPhase.choosing);
      expect([for (final t in c.tvs) t.name], ['Salón', 'Dormitorio']);
      expect(c.isTrusted(c.tvs.first), isTrue);
      await c.choose(c.tvs.first);
      expect(c.phase, CompanionPhase.ready);
    });

    test('una sola TV y ya emparejada (por «Enviar a la TV»): entra sola',
        () async {
      await known(salon, remembered: false);
      await c.start();
      expect(c.phase, CompanionPhase.ready);
    });

    test('si falla la búsqueda no se rompe: como si no hubiera TV', () async {
      final broken = CompanionController(
        discover: () async => throw StateError('sin mDNS'),
        newClient: net.hub,
        memory: net.memory,
      );
      await broken.start();
      expect(broken.problem, CompanionProblem.noTv);
      broken.dispose();
    });
  });

  group('la segunda noche', () {
    test('entra sin buscar ni preguntar, aunque la búsqueda tarde', () async {
      await known(salon);
      net.discoverTakes = const Duration(seconds: 2);
      final watch = Stopwatch()..start();
      await c.start();
      expect(c.phase, CompanionPhase.ready);
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
      expect(salon.connects, 1);
    });

    test('la TV cambió de dirección al despertar: la encuentra y entra',
        () async {
      await known(salon);
      salon.port = 50001; // lo recordado ya no vale
      await c.start();
      expect(c.phase, CompanionPhase.ready);
      expect(c.device?.port, 50001);
      expect(net.memory.device?.port, 50001);
    });

    test('la TV dormida: «no responde», y al encenderla Reintentar entra',
        () async {
      await known(salon);
      salon.asleep = true;
      await c.start();
      expect(c.phase, CompanionPhase.problem);
      expect(c.problem, CompanionProblem.unreachable);
      expect(c.tvName, 'Salón', reason: 'para decir cuál no responde');
      salon.asleep = false;
      await c.retry();
      expect(c.phase, CompanionPhase.ready);
    });

    test('dormida y además en otra dirección: Reintentar la encuentra',
        () async {
      await known(salon);
      salon.asleep = true;
      await c.start();
      salon
        ..asleep = false
        ..port = 50002;
      await c.retry();
      expect(c.phase, CompanionPhase.ready);
      expect(c.device?.port, 50002);
    });

    test('la TV olvidó este móvil (o se restauró una copia): pide el código '
        'y lo explica', () async {
      await known(salon);
      salon.tokens.clear();
      await c.start();
      expect(c.phase, CompanionPhase.pin);
      expect(c.forgotten, isTrue);
      await c.submitPin('111111');
      expect(c.phase, CompanionPhase.ready);
      expect(c.forgotten, isFalse);
    });
  });

  group('no se puede', () {
    test('TV con Rensi anterior al servicio', () async {
      await known(salon);
      salon.noCommands = true;
      await c.start();
      expect(c.problem, CompanionProblem.outdated);
    });

    test('TV que sabe de órdenes pero no de estas', () async {
      await known(salon);
      salon.noCompanion = true;
      await c.start();
      expect(c.problem, CompanionProblem.outdated);
    });

    test('función apagada en la TV; al encenderla, Reintentar entra',
        () async {
      await known(salon);
      salon.app.switchOn = false;
      await c.start();
      expect(c.problem, CompanionProblem.off);
      salon.app.switchOn = true;
      await c.retry();
      expect(c.phase, CompanionPhase.ready);
    });

    test('a este móvil solo le dejaron enviar: lo dice; al permitirlo, entra',
        () async {
      await known(salon);
      salon.allowed = {'send', 'bring'};
      await c.start();
      expect(c.problem, CompanionProblem.denied);
      expect(c.tvName, 'Salón');
      salon.allowed = {'send', 'bring', 'control'};
      await c.retry();
      expect(c.phase, CompanionPhase.ready);
    });

    test('le quitan el permiso con el móvil conectado', () async {
      await known(salon);
      await c.start();
      salon.allowed = {'send'};
      expect((await c.key('ok')).error, CommandError.forbidden);
      await until(() => c.phase == CompanionPhase.problem);
      expect(c.problem, CompanionProblem.denied);
      expect(salon.app.nav.pressed, isEmpty);
    });

    test('la apagan con el móvil conectado: la siguiente orden lo descubre',
        () async {
      await known(salon);
      await c.start();
      salon.app.switchOn = false;
      final r = await c.key('ok');
      expect(r.error, CommandError.off);
      await until(() => c.phase == CompanionPhase.problem);
      expect(c.problem, CompanionProblem.off);
    });

    test('sin conexión, una orden contesta en el acto: no hay botón muerto',
        () async {
      net.tvs.clear();
      await c.start();
      final watch = Stopwatch()..start();
      expect((await c.key('ok')).error, CompanionLocal.unreachable);
      expect((await c.playPause()).error, CompanionCode.nothing);
      expect(watch.elapsed, lessThan(const Duration(milliseconds: 200)));
    });
  });

  group('se pierde la conexión', () {
    setUp(() async {
      await known(salon);
      await c.start();
      expect(c.phase, CompanionPhase.ready);
    });

    test('la TV cortó (móvil bloqueado un rato): se reconecta solo y la '
        'orden llega', () async {
      salon.app.player.on = true;
      await c.refresh();
      for (final h in List.of(salon.hubs)) {
        h.drop();
      }
      final phases = <CompanionPhase>[];
      c.addListener(() => phases.add(c.phase));
      final r = await c.playPause();
      expect(r.ok, isTrue);
      expect(salon.app.player.playing, isFalse);
      expect(phases, contains(CompanionPhase.reconnecting));
      expect(c.phase, CompanionPhase.ready);
      // Reconectar usa el pase que ya tenía: no deja otro en la TV.
      expect(salon.tokens, hasLength(1));
      expect(net.trust.tokens, hasLength(1));
    });

    test('una tecla no se repite tras reconectar (no da lo mismo dos veces)',
        () async {
      for (final h in List.of(salon.hubs)) {
        h.drop();
      }
      final r = await c.key('down');
      expect(r.ok, isFalse);
      expect(c.phase, CompanionPhase.ready, reason: 'la conexión volvió');
      expect(salon.app.nav.pressed, isEmpty);
      expect((await c.key('down')).ok, isTrue);
      expect(salon.app.nav.pressed, ['down']);
    });

    test('un «no» de la TV no es una caída: ni reconecta ni repite',
        () async {
      salon.app.catalog.watchCode = HandoffCode.rejected;
      final connects = salon.connects;
      final phases = <CompanionPhase>[];
      c.addListener(() => phases.add(c.phase));
      final r = await c.watch(TvEntry.fromWire({
        'kind': 'vod',
        'ref': movieRef().toJson(),
        'title': 'Dune',
      })!);
      expect(r.error, HandoffCode.rejected);
      expect(phases, isNot(contains(CompanionPhase.reconnecting)));
      expect(salon.connects, connects);
      expect(salon.callsOf(SearchCommands.watch), hasLength(1));
    });

    test('con los tiempos de la app, la TV apagada se nota en 5 s como mucho',
        () async {
      // 1,5 s entre comprobaciones + 2 s de plazo: también con avisos de la TV.
      final real = CompanionController(
        discover: net.discover,
        newClient: net.hub,
        memory: net.memory,
        isOnWifi: () async => true,
      );
      expect(real.pollEvery + real.fastReply,
          lessThanOrEqualTo(const Duration(seconds: 5)));
      await real.start();
      await until(() => salon.registry.events.hasSubscribers('text'));
      final watch = Stopwatch()..start();
      salon.sleep();
      await until(() => real.phase == CompanionPhase.problem,
          within: const Duration(seconds: 5), why: 'notar la caída');
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      real.dispose();
    });

    test('la TV se apaga: lo dice en menos de 5 s y nada se queda colgado',
        () async {
      final watch = Stopwatch()..start();
      salon.sleep();
      await until(() => c.phase == CompanionPhase.problem,
          within: const Duration(seconds: 5), why: 'avisar de la caída');
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      expect(c.problem, CompanionProblem.unreachable);
      expect((await c.key('ok')).error, CompanionLocal.unreachable);
    });

    test('la TV tarda más de la cuenta: «no responde», sin esperar más',
        () async {
      salon.delay = const Duration(seconds: 2);
      final watch = Stopwatch()..start();
      final r = await c.key('ok');
      expect(r.ok, isFalse);
      expect(watch.elapsed, lessThan(const Duration(milliseconds: 1500)));
    });

    test('en segundo plano no se pregunta nada; al volver se comprueba',
        () async {
      c.setVisible(false);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final before = salon.calls.length;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(salon.calls.length, before);
      // Mientras tanto la TV cortó.
      for (final h in List.of(salon.hubs)) {
        h.drop();
      }
      c.setVisible(true);
      await until(() => salon.calls.length > before && c.phase == CompanionPhase.ready,
          why: 'reconectar al volver');
    });

    test('la TV olvida el móvil estando conectado: pasa a pedir el código',
        () async {
      salon.forgetPhones();
      await c.key('ok');
      await until(() => c.phase == CompanionPhase.pin);
      expect(c.forgotten, isTrue);
    });
  });

  group('escribir', () {
    setUp(() async {
      await known(salon);
      await c.start();
    });

    test('al entrar ya sabe qué campo tiene la TV', () {
      expect(c.textKnown, isTrue);
      expect(c.text!.label, 'Buscar');
      expect(c.text!.kind, RemoteTextKind.search);
      expect(c.text!.canSubmit, isTrue);
    });

    test('teclear deprisa: llega lo último, sin una orden por letra',
        () async {
      const word = 'la casa de papel';
      for (var i = 1; i <= word.length; i++) {
        c.type(word.substring(0, i));
      }
      expect(c.typingPending, isTrue);
      await until(() => !c.typingPending);
      expect(salon.app.field!.value, word);
      expect(salon.callsOf(TextCommands.set).length, lessThan(word.length));
      expect(c.typeError, isNull);
    });

    test('Intro espera a que llegue lo escrito', () async {
      c.type('dune');
      final r = await c.submitText();
      expect(r.ok, isTrue);
      expect(salon.app.field!.value, 'dune');
      expect(salon.app.field!.submitted, 1);
    });

    test('la TV se queda sin campo mientras se escribe: lo dice', () async {
      salon.app.field = null;
      c.type('x');
      await until(() => c.typeError != null);
      expect(c.typeError, CompanionCode.noField);
      expect(c.text, isNull);
    });

    test('un campo que la TV no cuenta: se escribe a ciegas y no se pisa',
        () async {
      salon.app.field =
          FakeField(label: 'Usuario', kind: RemoteTextKind.text, echo: false)
            ..value = 'lo-que-habia';
      await c.refresh();
      expect(c.text!.echo, isFalse);
      expect(c.text!.secret, isFalse);
      expect(c.text!.value, '');
      c.type('nuevo');
      await until(() => !c.typingPending);
      expect(salon.app.field!.value, 'nuevo');
      expect(c.typeError, isNull);
    });

    test('la TV está preguntando algo: escribir y las teclas dicen «busy»',
        () async {
      final asking = TvOnlyPrompts.enter('prueba');
      addTearDown(() => TvOnlyPrompts.leave(asking));
      expect((await c.key('ok')).error, HandoffCode.busy);
      c.type('x');
      await until(() => c.typeError != null);
      expect(c.typeError, HandoffCode.busy);
      expect(c.phase, CompanionPhase.ready);
    });

    test('recorte de la TV: el móvil se queda con lo que cupo', () async {
      salon.app.field = FakeField(label: 'Buscar', maxLength: 4);
      await c.refresh();
      c.type('dunes de arena');
      await until(() => !c.typingPending);
      expect(salon.app.field!.value, 'dune');
      expect(c.text!.value, 'dune');
    });

    test('lo escrito en la TV con su mando llega al móvil', () async {
      final before = c.textRevision;
      salon.app.field!.value = 'desde el mando';
      await until(() => c.text?.value == 'desde el mando', why: 'ver el texto');
      expect(c.textRevision, greaterThan(before));
    });

    test('la TV avisa del cambio de campo sin esperar al sondeo', () async {
      final slow = net.controller(pollEvery: const Duration(seconds: 30));
      await slow.start();
      await until(() => salon.registry.events.hasSubscribers('text'));
      salon.app.field = FakeField(label: 'Clave del asistente', secret: true);
      await salon.publishText();
      await until(() => slow.text?.label == 'Clave del asistente');
      expect(slow.text!.secret, isTrue);
      expect(slow.text!.value, '');
      slow.dispose();
    });

    test('lo escrito mientras no hay conexión se envía al volver', () async {
      for (final h in List.of(salon.hubs)) {
        h.drop();
      }
      c.type('pendiente');
      await until(() => salon.app.field!.value == 'pendiente',
          why: 'enviar al reconectar');
      expect(c.phase, CompanionPhase.ready);
    });

    test('el freno de la TV no pierde lo escrito', () async {
      var first = true;
      salon.registry
        ..unregister([TextCommands.set])
        ..register(AppCommand(
          name: TextCommands.set,
          roles: CommandRoles.everyone,
          run: (c, a) {
            if (first) {
              first = false;
              return const CommandResult.error(CommandError.rate);
            }
            salon.app.field!.value = a['value'] as String;
            return CommandResult.ok({'len': (a['value'] as String).length});
          },
        ));
      c.type('despacio');
      await until(() => salon.app.field!.value == 'despacio',
          within: const Duration(seconds: 4));
    });
  });

  group('lo que se ve', () {
    setUp(() async {
      await known(salon);
      await c.start();
    });

    test('nada reproduciéndose', () async {
      await c.refresh();
      expect(c.playerKnown, isTrue);
      expect(c.player, isNull);
      expect((await c.playPause()).error, CompanionCode.nothing);
      expect((await c.seekBy(10000)).error, CompanionCode.nothing);
    });

    test('se entera solo de lo que empieza y de lo que acaba', () async {
      salon.app.player.on = true;
      await until(() => c.player != null);
      expect(c.player!.title, 'Episodio 1');
      expect(c.player!.seriesTitle, 'Severance');
      expect(c.player!.hasNext, isTrue);
      salon.app.player.on = false;
      await until(() => c.player == null);
    });

    test('pausa: se ve al instante y manda «pausar», no «alternar»',
        () async {
      salon.app.player.on = true;
      await c.refresh();
      final done = c.playPause();
      expect(c.player!.playing, isFalse, reason: 'sin esperar a la TV');
      expect((await done).ok, isTrue);
      expect(salon.callsOf(PlaybackCommands.toggle), ['{play: false}']);
      expect(salon.app.player.playing, isFalse);
    });

    test('±10 s manda la posición, no el salto (se puede repetir)', () async {
      salon.app.player.on = true;
      await c.refresh();
      await c.seekBy(10000);
      expect(salon.callsOf(PlaybackCommands.seek), ['{pos: 70000}']);
      await c.seekBy(-999999);
      expect(salon.app.player.posMs, 0);
    });

    test('en directo no ofrece saltar', () async {
      salon.app.player
        ..on = true
        ..live = true;
      await c.refresh();
      expect(c.player!.canSeek, isFalse);
      expect((await c.seekTo(5)).error, CompanionCode.live);
    });

    test('siguiente, y en el último lo dice', () async {
      salon.app.player
        ..on = true
        ..index = 1;
      await c.refresh();
      expect((await c.nextEpisode()).ok, isTrue);
      expect((await c.nextEpisode()).error, CompanionCode.last);
    });

    test('detener', () async {
      salon.app.player.on = true;
      await c.refresh();
      expect((await c.stop()).ok, isTrue);
      expect(c.player, isNull);
      expect(salon.app.player.stoppedBy, 'Pixel');
    });

    test('audio, subtítulos y velocidad', () async {
      salon.app.player.on = true;
      await c.refresh();
      final tracks = TvTracks.fromWire((await c.tracks()).data);
      expect(tracks.audio.map((t) => t.language), ['spa', 'eng']);
      expect(tracks.subtitlesOff, isTrue);
      expect((await c.setAudio('2')).ok, isTrue);
      expect((await c.setSubtitle('3')).ok, isTrue);
      expect(salon.app.player.subtitle, '3');
      expect((await c.setSpeed(150)).ok, isTrue);
      expect(c.player!.rate, 1.5);
    });
  });

  group('catálogo', () {
    late CompanionSearchModel m;
    setUp(() async {
      await known(salon);
      await c.start();
      m = CompanionSearchModel(c, debounce: const Duration(milliseconds: 20));
    });
    tearDown(() => m.dispose());

    test('buscar espera a que se deje de teclear y trae los tres tipos',
        () async {
      m.setQuery('d');
      m.setQuery('du');
      m.setQuery('dune');
      expect(m.loading, isTrue);
      await until(() => !m.loading);
      expect(salon.callsOf(SearchCommands.query).length, 3,
          reason: 'una por tipo, no una por letra');
      expect(m.resultsOf(CatalogEntry.vod).map((e) => e.title),
          ['Dune', 'Dune: Parte Dos']);
      expect(m.resultsOf(CatalogEntry.vod).first.image, '',
          reason: 'la carátula del proveedor no viaja');
      expect(m.resultsOf(CatalogEntry.vod)[1].image, publicImage);
      expect(m.error, isNull);
    });

    test('sin resultados', () async {
      m.setQuery('zzz');
      await until(() => !m.loading);
      expect(m.isEmpty, isTrue);
      expect(m.error, isNull);
    });

    test('borrar lo escrito vuelve a la portada y olvida la búsqueda',
        () async {
      m.setQuery('dune');
      m.setQuery('');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(m.loading, isFalse);
      expect(m.isEmpty, isTrue);
      expect(salon.callsOf(SearchCommands.query), isEmpty);
    });

    test('la TV sin lista', () async {
      salon.app.catalog.hasSource = false;
      m.setQuery('dune');
      await until(() => !m.loading);
      expect(m.error, CompanionCode.noSource);
    });

    test('ver más', () async {
      final small = CompanionSearchModel(c,
          debounce: const Duration(milliseconds: 10), pageSize: 1);
      small.setQuery('dune');
      await until(() => !small.loading);
      expect(small.resultsOf(CatalogEntry.vod), hasLength(1));
      expect(small.hasMore(CatalogEntry.vod), isTrue);
      await small.loadMore(CatalogEntry.vod);
      expect(small.resultsOf(CatalogEntry.vod), hasLength(2));
      expect(small.hasMore(CatalogEntry.vod), isFalse);
      small.dispose();
    });

    test('«Ver en la TV» desde un resultado', () async {
      m.setQuery('dune');
      await until(() => !m.loading);
      final r = await c.watch(m.resultsOf(CatalogEntry.vod).first);
      expect(r.ok, isTrue);
      expect(salon.app.catalog.watched.single.ref.id, '4711');
      await until(() => c.player?.title == 'Dune');
    });

    test('«Seguir viendo» abre por donde se quedó', () async {
      await m.loadLibrary();
      final first = m.continueWatching!.first;
      expect(first.posMs, 600000);
      expect(first.progress, closeTo(0.066, 0.01));
      await c.watch(first);
      expect(salon.app.catalog.watched.single.posMs, 600000);
      await c.watch(first, resume: false);
      expect(salon.app.catalog.watched.last.posMs, 0);
    });

    test('protegido: «Desbloquea en la TV»', () async {
      salon.app.catalog.watchCode = CompanionCode.parental;
      m.setQuery('dune');
      await until(() => !m.loading);
      final r = await c.watch(m.resultsOf(CatalogEntry.vod).first);
      expect(r.error, CompanionCode.parental);
    });

    test('la TV cerrada con PIN: locked en todo', () async {
      salon.app.locked = true;
      m.setQuery('dune');
      await until(() => !m.loading);
      expect(m.error, CommandError.locked);
      expect((await c.key('ok')).error, CommandError.locked);
    });

    test('«Ver después»: guardar desde un resultado y verlo en la lista',
        () async {
      await m.loadLibrary();
      expect(m.watchLater, isEmpty);
      m.setQuery('dune');
      await until(() => !m.loading);
      final e = m.resultsOf(CatalogEntry.vod).first;
      final r = await c.save(e.keyArgs, true);
      expect(r.data['saved'], isTrue);
      m.markSaved(e, true);
      expect(m.watchLater!.single.title, 'Dune');
      await m.loadLibrary();
      expect(m.watchLater!.single.saved, isTrue);
      await c.save(e.keyArgs, false);
      m.markSaved(e, false);
      expect(m.watchLater, isEmpty);
    });

    test('una serie: sus episodios, y uno a la TV', () async {
      m.setQuery('sever');
      await until(() => !m.loading);
      final show = m.resultsOf(CatalogEntry.show).single;
      expect(show.isShow, isTrue);
      final eps = TvEntry.listFromWire(
          (await c.episodesOf(show.show!)).data['items']);
      expect(eps.map((e) => e.episode), [1, 2, 3]);
      expect((await c.watch(eps[1])).ok, isTrue);
      expect(salon.app.catalog.watched.single.ref.id, 'e2');
    });

    test('abrir ficha con la TV reproduciendo: lo dice', () async {
      salon.app.catalog.detailCode = CompanionCode.inPlayer;
      m.setQuery('dune');
      await until(() => !m.loading);
      final r = await c.openDetail(m.resultsOf(CatalogEntry.vod).first);
      expect(r.error, CompanionCode.inPlayer);
    });
  });

  group('dos TV', () {
    setUp(() async {
      net.tvs.add(dormitorio);
      await known(salon);
      await c.start();
      await until(() => c.tvs.length == 2, why: 'ver las dos TV');
      salon.app.player
        ..on = true
        ..nowRef = movieRef()
        ..posMs = 90000;
      await c.refresh();
    });

    test('la otra TV se ofrece para pasarle lo que se ve', () {
      expect(c.otherTvs.single.name, 'Dormitorio');
    });

    test('pasar a la otra TV: abre allí por donde iba y aquí deja de verse',
        () async {
      await net.trust.save(dormitorio.id, dormitorio.issue());
      final code = await c.moveTo(c.otherTvs.single);
      expect(code, HandoffCode.opened);
      final got = dormitorio.app.catalog.watched.single;
      expect(got.ref.id, '4711');
      expect(got.posMs, 90000);
      expect(salon.app.player.stopped, 1);
      expect(c.phase, CompanionPhase.ready);
      expect(c.tvName, 'Dormitorio');
      expect(net.memory.device?.tvId, 'tv-dormitorio');
      await until(() => c.player?.title == 'Dune');
    });

    test('la otra TV pide su código: se escribe y termina de pasar',
        () async {
      final code = await c.moveTo(c.otherTvs.single);
      expect(code, CompanionController.needsPin);
      expect(c.phase, CompanionPhase.pin);
      expect(c.moving, isTrue);
      expect(c.tvName, 'Dormitorio');
      expect(salon.app.player.stopped, 0, reason: 'aún no se ha pasado nada');
      await c.submitPin('999999');
      expect(c.wrongPin, isTrue);
      await c.submitPin('222222');
      expect(c.takeMoveResult(), HandoffCode.opened);
      expect(c.takeMoveResult(), isNull, reason: 'se lee una vez');
      expect(dormitorio.app.catalog.watched.single.posMs, 90000);
      expect(salon.app.player.stopped, 1);
      expect(c.tvName, 'Dormitorio');
      expect(c.phase, CompanionPhase.ready);
    });

    test('cancelar a medias: sigue en la TV de antes, que no se toca',
        () async {
      await c.moveTo(c.otherTvs.single);
      await c.cancelMove();
      expect(c.phase, CompanionPhase.ready);
      expect(c.tvName, 'Salón');
      expect(c.moving, isFalse);
      expect(salon.app.player.on, isTrue);
      expect((await c.playPause()).ok, isTrue);
    });

    test('la otra TV no tiene esa lista: aquí sigue viéndose', () async {
      await net.trust.save(dormitorio.id, dormitorio.issue());
      dormitorio.app.catalog.hasSource = false;
      final code = await c.moveTo(c.otherTvs.single);
      expect(code, CompanionCode.noSource);
      expect(salon.app.player.stopped, 0);
      expect(c.tvName, 'Salón');
      expect(c.phase, CompanionPhase.ready);
      expect((await c.playPause()).ok, isTrue);
    });

    test('la otra TV pide el PIN parental: se pasa, y se suelta al abrir',
        () async {
      await net.trust.save(dormitorio.id, dormitorio.issue());
      dormitorio.app.catalog.watchCode = CompanionCode.parental;
      final code = await c.moveTo(c.otherTvs.single);
      expect(code, HandoffCode.parental);
      expect(c.tvName, 'Dormitorio');
      expect(salon.app.player.stopped, 0,
          reason: 'hasta que no escriban el PIN allí, aquí sigue');
    });

    test('la otra TV no responde', () async {
      final other = c.otherTvs.single;
      dormitorio.asleep = true;
      expect(await c.moveTo(other), CompanionLocal.unreachable);
      expect(c.tvName, 'Salón');
      expect(c.phase, CompanionPhase.ready);
    });

    test('con una lista M3U no se puede desde el móvil, y lo dice', () async {
      salon.app.player.nowRef = HandoffRef(
          contentType: 'vod', urlKey: 'k' * 43, title: 'Suelto', source: source);
      expect(await c.moveTo(c.otherTvs.single), CompanionLocal.cannotMove);
      expect(dormitorio.connects, 0);
    });

    test('nada reproduciéndose, o la misma TV', () async {
      expect(await c.moveTo(salon.asDevice), CompanionLocal.sameTv);
      salon.app.player.on = false;
      expect(await c.moveTo(c.otherTvs.single), CompanionCode.nothing);
    });

    test('si la TV sabe pasarlo ella, lo hace ella (vale para M3U)',
        () async {
      expect(await c.moveTargets(), isNull,
          reason: 'esta TV no sabe: queda el camino del móvil');
      salon.knowsHandoffSend([('0123456789abcdef', 'Dormitorio')]);
      // Una lista M3U: el móvil solo no podría.
      salon.app.player.nowRef = HandoffRef(
          contentType: 'vod', urlKey: 'k' * 43, title: 'Suelto', source: source);
      final targets = (await c.moveTargets())!;
      expect(targets.single.name, 'Dormitorio');
      expect(await c.moveVia(targets.single), CompanionLocal.moved);
      expect(salon.sent, ['0123456789abcdef']);
      expect(dormitorio.connects, 0, reason: 'el móvil no habla con la otra');
      expect(c.tvName, 'Salón');
      await until(() => c.player == null, why: 'aquí dejó de verse');
    });

    test('pasar por la TV: sin otras TV, y cada motivo de que no se pueda',
        () async {
      salon.knowsHandoffSend([]);
      expect(await c.moveTargets(), isEmpty);
      for (final code in [
        'no_source', 'parental', 'unreachable', 'failed', 'cannot_move', //
        'nothing', 'busy',
      ]) {
        final tv = FakeTvBox('Salón', 'tv-$code')
          ..knowsHandoffSend([('0123456789abcdef', 'Dormitorio')],
              sendCode: code);
        final n = FakeNetwork([tv]);
        await n.trust.save(tv.id, tv.issue(), name: tv.name);
        n.memory.device = tv.asDevice;
        final other = n.controller();
        await other.start();
        final target = (await other.moveTargets())!.single;
        expect(await other.moveVia(target), code);
        expect(other.phase, CompanionPhase.ready, reason: code);
        other.dispose();
      }
    });

    test('ids que no son los de la TV no se ofrecen', () async {
      salon.knowsHandoffSend([
        ('192.0.2.7', 'Con dirección'),
        ('0123456789abcdef', 'Buena'),
        ('ABCDEF0123456789', 'Mayúsculas'),
      ]);
      expect((await c.moveTargets())!.map((t) => t.name), ['Buena']);
    });

    test('cambiar de TV desde la lista', () async {
      await net.trust.save(dormitorio.id, dormitorio.issue());
      await c.showTvs();
      expect(c.phase, CompanionPhase.choosing);
      await c.choose(c.tvs.firstWhere((t) => t.name == 'Dormitorio'));
      expect(c.phase, CompanionPhase.ready);
      expect(c.tvName, 'Dormitorio');
      expect(salon.hubs, isEmpty, reason: 'la conexión con la otra se cerró');
    });
  });

  test('lo que llega del cable se vuelve a filtrar en el móvil', () {
    final e = TvEntry.fromWire({
      'kind': 'vod',
      'ref': movieRef().toJson(),
      'title': '$providerUrl/movie/$providerUser/$providerPass/1.mkv',
      'img': providerImage,
    })!;
    expect(e.title, '');
    expect(e.image, '');
    expect(TvEntry.fromWire({'kind': 'vod'}), isNull);
    expect(TvEntry.fromWire({'kind': 'otra', 'ref': movieRef().toJson()}),
        isNull);
    expect(TvEntry.fromWire('x'), isNull);
    expect(
        TvEntry.listFromWire([
          1,
          {'kind': 'show', 'show': {'sid': '77', 'src': source}},
        ]).single.isShow,
        isTrue);
  });
}
